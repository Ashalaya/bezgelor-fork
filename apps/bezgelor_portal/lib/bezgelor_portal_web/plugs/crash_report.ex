defmodule BezgelorPortalWeb.Plugs.CrashReport do
  @moduledoc """
  `POST /errors.php`: the game client's crash and error reports (#2072). The client sends them to
  `http://crash.na.wildstar-online.com/errors.php` (a loader can send that host to this site) as
  `multipart/form-data` with four parts, in this order:

    * `Id` (text): `Program=`, `Build=`, `Type=`, `Address=`, `Hash=`, `Machine=`, `Date=`, `Time=` lines;
    * `Info` (file): a text report, the exception, CPU and modules, a call stack, the Windows user and computer
      name, and the whole command line the client was started with;
    * `Dump` (file): a Windows minidump (the stacks of all threads; all memory only with `/fulldump`);
    * `Log` (file): the game's log.

  Each report is kept under the server's data folder (`BezgelorPortal.ClientFiles`):
  `crash-reports/<hash>/<UTC date and time>-<n>/` with `id.txt`, `info.txt`, `dump.dmp` and `log.txt` (the
  parts it had). `<hash>` is the `Hash=` value (letters and digits only; `unknown` without one), the crash's
  signature, so the reports of one crash are together. The client reads nothing but the status code; any
  answer is fine, and it retries a failed upload after 30 s, then doubling. The answer is always 200.

  **No password or sign-in token of the command line is stored**: the client takes `/password` and `/authtoken`
  there and writes them into `Info` as they are. `without_secrets/1` removes their values from the text parts
  before they are written. The dump is kept as it is. The parts are read in memory: `Plug.Parsers` would first write
  each file part, as it arrived, to a file in the machine's temporary folder that other accounts can read.

  **Only the server's own account can open a report**, as the privacy page says: the folders are 0700 and the files
  0600, whatever the umask (`BezgelorPortal.ClientFiles.keep_crash_report/4`). A report whose files cannot be made
  private is not kept.

  Each kept report is also a bug report (`BezgelorDb.BugReports`, source `client_crash`, area
  `other`), so crashes reach staff the way players' reports do: one open report per crash hash on this
  server instance, which later uploads of the same crash join (`"reports"` counts them, `"dirs"` names
  their folders). The upload names no player, so the report is filed by the client's system identity
  (`BezgelorDb.Schema.BugReport.client_account_id/0`) with no character, and the `Machine=` line is
  not copied into it.

  The plug runs before `Plug.Parsers`, so a report may be larger than the site's forms: at most
  #{div(64_000_000, 1_000_000)} MB. At most 1,000 reports are kept; past that a report is answered and
  dropped, so an anonymous sender cannot fill the disk. `BezgelorPortal.CrashReportRetention` deletes a report
  after 90 days.

  **The front web server must pass `POST /errors.php` on over plain HTTP** (#2499, deploy/caddy-site.tmpl).
  The client opens its request without WinHTTP's secure flag, whatever its address says, and writes the body as it
  goes, so WinHTTP has no copy to send again after a redirect: the repeated request declares the full
  `Content-Length` and carries no body. While the site redirected plain HTTP to HTTPS, no report arrived.

  **An upload that ends early keeps its whole parts** (#2499). The plug reads the body itself, a kilobyte at a
  time, and when the connection closes first it parses what arrived: the parts that arrived whole are
  kept, and a part cut off is left out (with the last kilobyte read, the closing boundary may be lost
  and the last part with it). `Id` and `Info` come first, so a crash is filed from them even when its dump is
  cut off.
  """
  @behaviour Plug

  import Plug.Conn

  require Logger

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.ClientFiles

  @max_bytes 64_000_000
  @max_reports 1_000
  # The body is read this much at a time: a read the connection's close cuts short loses what it had
  # read (Bandit reads exactly the length asked for, `Bandit.HTTP1.Socket.read_data/2`), so an upload
  # that ends early loses at most its last kilobyte.
  @read_bytes 1_024
  @parts %{"Id" => "id.txt", "Info" => "info.txt", "Dump" => "dump.dmp", "Log" => "log.txt"}
  # The `Id` lines a bug report keeps (not `Machine=`, the player's computer name).
  @id_keys ~w(Program Build Type Address)

  @text_parts ~w(Id Info Log)

  # The command line as the client prints it: the arguments with a space between them, one with a space in it in
  # double quotes and nothing escaped. An option starts with `-`, `/` or a dash (bytes 0x96 and 0x97, or the same two
  # in UTF-8). Bytes, not characters: the text has the player's own code page.
  @dash ~S"(?:[-/\x96\x97]|\xE2\x80[\x93\x94])"
  @secret "#{@dash}+(?:password|authtoken)"
  # A quoted value goes on to the quote before the next option, or to the line's end: a quote inside it does not end it.
  @quoted ~S"[^\r\n]*?" <> "(?:\"(?=[ \\t]+\"?#{@dash})|(?=[\\r\\n]|\\z))"
  # Windows allows 32,767 characters in a command line.
  @max_command_line 100_000

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: ["errors.php"]} = conn, _opts) do
    conn = receive_report(conn)

    try do
      conn |> put_resp_content_type("text/plain") |> send_resp(200, "OK") |> halt()
    rescue
      # The client has gone: nothing to answer.
      _ -> halt(conn)
    end
  end

  def call(conn, _opts), do: conn

  # Parameters given as such (a test's `post/3` with a map): nothing to read.
  defp receive_report(%Plug.Conn{body_params: params} = conn)
       when not is_struct(params, Plug.Conn.Unfetched) do
    store(params)
    conn
  end

  defp receive_report(conn) do
    case read_all(conn, []) do
      {:ok, body, conn} ->
        parse_and_store(conn, body)
        conn

      {:closed, body, reason} ->
        Logger.info(
          "[CrashReport] the upload ended early (#{IO.iodata_length(body)} of " <>
            "#{declared_length(conn)} bytes, #{reason}): keeping its whole parts"
        )

        parse_and_store(conn, whole_parts(IO.iodata_to_binary(body), boundary(conn)))
        conn

      {:too_large, conn} ->
        Logger.info("[CrashReport] refused: over #{@max_bytes} bytes")
        conn
    end
  end

  # The whole body: `{:ok, iodata, conn}`, `{:closed, iodata so far, reason}` when the connection
  # closed first (the server raises), or `{:too_large, conn}`.
  defp read_all(conn, acc, size \\ 0) do
    case read_body(conn, length: @read_bytes, read_length: @read_bytes) do
      {:ok, data, conn} ->
        {:ok, [acc, data], conn}

      {:more, data, conn} ->
        size = size + byte_size(data)
        if size > @max_bytes, do: {:too_large, conn}, else: read_all(conn, [acc, data], size)

      {:error, reason} ->
        {:closed, acc, inspect(reason)}
    end
  rescue
    e -> {:closed, acc, Exception.message(e)}
  catch
    :exit, reason -> {:closed, acc, inspect(reason)}
  end

  # Reads the parts of a multipart body, in memory, and keeps the report. What went wrong is logged by its kind only:
  # an error's message can quote the upload.
  defp parse_and_store(conn, body) do
    if boundary(conn) do
      body_conn =
        Plug.Adapters.Test.Conn.conn(
          %Plug.Conn{req_headers: Enum.filter(conn.req_headers, &(elem(&1, 0) == "content-type"))},
          "POST",
          "/errors.php",
          IO.iodata_to_binary(body)
        )

      body_conn |> read_parts(%{}) |> store()
    else
      :ignored
    end
  rescue
    e ->
      Logger.info("[CrashReport] refused: #{inspect(e.__struct__)}")
      :refused
  end

  defp read_parts(conn, parts) do
    case read_part_headers(conn) do
      {:ok, headers, conn} ->
        {data, conn} = read_part(conn, [])
        name = part_name(headers)
        read_parts(conn, if(Map.has_key?(@parts, name), do: Map.put(parts, name, data), else: parts))

      {:done, _conn} ->
        parts

      {:error, :too_large, _conn} ->
        raise Plug.Parsers.RequestTooLargeError
    end
  end

  defp read_part(conn, acc) do
    case read_part_body(conn, length: @max_bytes) do
      {:ok, data, conn} -> {IO.iodata_to_binary([acc, data]), conn}
      {:more, data, conn} -> read_part(conn, [acc, data])
      {:done, conn} -> {IO.iodata_to_binary(acc), conn}
    end
  end

  # `form-data; name="Info"; filename="..."`
  defp part_name(headers) do
    with {_, disposition} <- List.keyfind(headers, "content-disposition", 0),
         [_, params] <- :binary.split(disposition, ";") do
      Plug.Conn.Utils.params(params)["name"]
    else
      _ -> nil
    end
  end

  @doc """
  The parts of a multipart `body` cut off at some point that arrived whole: the body up to the start of
  the part that was cut off, closed with the final boundary. A body that has its final boundary is
  returned as it is; one with no whole part is `""`.
  """
  @spec whole_parts(binary(), String.t() | nil) :: binary()
  def whole_parts(body, nil), do: body

  def whole_parts(body, boundary) do
    delimiter = "--" <> boundary

    if String.contains?(body, delimiter <> "--") do
      body
    else
      case :binary.matches(body, "\r\n" <> delimiter) do
        [] ->
          ""

        matches ->
          binary_part(body, 0, elem(List.last(matches), 0)) <> "\r\n" <> delimiter <> "--\r\n"
      end
    end
  end

  @doc """
  `text` without the values of the client's `/password` and `/authtoken` options: in any case, quoted or not, after
  a space, `=` or `:`, or with option and value in one pair of quotes. Where the end of a value is unclear, more is
  removed rather than less.
  """
  @spec without_secrets(binary()) :: binary()
  def without_secrets(text) when is_binary(text) do
    option = Regex.compile!(@secret, "i")

    if Regex.match?(option, text) do
      text
      |> :binary.split("\n", [:global])
      |> Enum.map_join("\n", &line_without_secrets(&1, option))
    else
      text
    end
  end

  # Too long for a command line, and for a search through it: cut after the option.
  defp line_without_secrets(line, option) when byte_size(line) > @max_command_line do
    case Regex.run(option, line, return: :index) do
      [{at, length}] -> binary_part(line, 0, at + length) <> " [removed]"
      nil -> line
    end
  end

  defp line_without_secrets(line, _option) do
    # "/password=two words", then: /password "two words", /password word, /password=word
    one_argument = Regex.compile!(~s/"(#{@secret}[ \\t]*[=: \\t])#{@quoted}/, "i")

    two_arguments =
      Regex.compile!(
        ~s/(?<![^\\s"])(#{@secret}(?:[ \\t]*[=:][ \\t]*|[ \\t]+))(?:"#{@quoted}|[^ \\r\\n]+)/,
        "i"
      )

    line = Regex.replace(one_argument, line, ~S("\1[removed]"))
    Regex.replace(two_arguments, line, ~S(\1[removed]))
  end

  defp boundary(conn) do
    with [content_type | _] <- get_req_header(conn, "content-type"),
         {:ok, "multipart", "form-data", %{"boundary" => boundary}} <-
           Plug.Conn.Utils.media_type(content_type) do
      boundary
    else
      _ -> nil
    end
  end

  defp declared_length(conn), do: List.first(get_req_header(conn, "content-length")) || "unknown"

  @doc false
  # `chmod` sets a file's or folder's mode, as `File.chmod/2` does.
  def store(params, chmod \\ &File.chmod/2)

  def store(params, chmod) when is_map(params) do
    root = ClientFiles.crash_reports_dir()

    files =
      for {field, file} <- @parts, text = params[field], is_binary(text) do
        {file, if(field in @text_parts, do: without_secrets(text), else: text)}
      end

    cond do
      files == [] ->
        :ignored

      count(root) >= @max_reports ->
        Logger.warning("[CrashReport] #{@max_reports} reports kept already: one dropped")
        :full

      true ->
        dir = Path.join(hash(params["Id"]), stamp())

        case ClientFiles.keep_crash_report(root, dir, files, chmod) do
          :ok ->
            Logger.info("[CrashReport] kept #{dir}")
            file_report(params["Id"], dir)
            {:ok, Path.join(root, dir)}

          {:error, reason} ->
            Logger.error("[CrashReport] not kept, its files could not be written privately: #{inspect(reason)}")
            {:error, reason}
        end
    end
  end

  def store(_params, _chmod), do: :ignored

  # Files the kept report as a bug report, or counts it on the open one for the same crash. A
  # failure is logged: the files are kept and the client is answered all the same.
  defp file_report(id, dir) do
    hash = hash(id)

    result =
      case BugReports.open_client_crash(hash) do
        nil -> BugReports.create(report_attrs(id, hash, dir))
        report -> BugReports.add_client_crash(report, dir)
      end

    with {:error, reason} <- result, do: Logger.warning("[CrashReport] not filed: #{inspect(reason)}")
    result
  rescue
    e -> Logger.warning("[CrashReport] not filed: #{Exception.message(e)}")
  end

  defp report_attrs(id, hash, dir) do
    id = is_binary(id) && without_secrets(id)
    fields = for key <- @id_keys, value = id_line(id, key), into: %{}, do: {String.downcase(key), value}

    text =
      "Client crash: #{fields["type"] || "unknown"} at #{fields["address"] || "unknown"} in " <>
        "#{fields["program"] || "the client"}, build #{fields["build"] || "unknown"}."

    %{
      account_id: BugReport.client_account_id(),
      source: "client_crash",
      area: "other",
      description: String.slice(text, 0, BugReport.max_description()),
      context: %{"client_crash" => Map.merge(fields, %{"hash" => hash, "reports" => 1, "dirs" => [dir]})}
    }
  end

  # One `Key=value` line of the Id part, printable and at most 100 characters, or nil.
  defp id_line(id, key) when is_binary(id) do
    with [_, value] <- Regex.run(~r/^#{key}=(.*)$/m, id),
         clean when clean != "" <-
           value |> String.replace(~r/[^\x20-\x7E]/, "") |> String.trim() |> String.slice(0, 100) do
      clean
    else
      _ -> nil
    end
  end

  defp id_line(_id, _key), do: nil

  # `Hash=` of the Id part, letters and digits only.
  defp hash(id) when is_binary(id) do
    with [_, value] <- Regex.run(~r/^Hash=(.*)$/m, id),
         clean when clean != "" <- String.replace(value, ~r/[^A-Za-z0-9]/, "") |> String.slice(0, 64) do
      clean
    else
      _ -> "unknown"
    end
  end

  defp hash(_id), do: "unknown"

  defp stamp do
    now = DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")
    "#{now}-#{System.unique_integer([:positive])}"
  end

  defp count(root) do
    case File.ls(root) do
      {:ok, hashes} -> Enum.sum(for h <- hashes, {:ok, reports} <- [File.ls(Path.join(root, h))], do: length(reports))
      _ -> 0
    end
  end
end
