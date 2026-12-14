defmodule BezgelorPortalWeb.Plugs.CrashReport do
  @moduledoc """
  `POST /errors.php`: the game client's crash and error reports (#2072). The client sends them to
  `http://crash.na.wildstar-online.com/errors.php` (a loader can send that host to this site) as
  `multipart/form-data` with four parts, in this order:

    * `Id` (text): `Program=`, `Build=`, `Type=`, `Address=`, `Hash=`, `Machine=`, `Date=`, `Time=` lines;
    * `Info` (file): a text report, the exception, CPU and modules, and a call stack;
    * `Dump` (file): a Windows minidump;
    * `Log` (file): the game's log.

  Each report is kept under the server's data folder (`BezgelorPortal.ClientFiles`):
  `crash-reports/<hash>/<UTC date and time>-<n>/` with `id.txt`, `info.txt`, `dump.dmp` and `log.txt` (the
  parts it had). `<hash>` is the `Hash=` value (letters and digits only; `unknown` without one), the crash's
  signature, so the reports of one crash are together. The client reads nothing but the status code; any
  answer is fine, and it retries a failed upload after 30 s, then doubling. The answer is always 200.

  Each kept report is also a bug report (`BezgelorDb.BugReports`, source `client_crash`, area
  `other`), so crashes reach staff the way players' reports do: one open report per crash hash on this
  server instance, which later uploads of the same crash join (`"reports"` counts them, `"dirs"` names
  their folders). The upload names no player, so the report is filed by the client's system identity
  (`BezgelorDb.Schema.BugReport.client_account_id/0`) with no character, and the `Machine=` line is
  not copied into it.

  The plug runs before `Plug.Parsers`, so a report may be larger than the site's forms: at most
  #{div(64_000_000, 1_000_000)} MB. At most 1,000 reports are kept; past that a report is answered and
  dropped, so an anonymous sender cannot fill the disk.
  """
  @behaviour Plug

  import Plug.Conn

  require Logger

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.ClientFiles

  @max_bytes 64_000_000
  @max_reports 1_000
  @parts %{"Id" => "id.txt", "Info" => "info.txt", "Dump" => "dump.dmp", "Log" => "log.txt"}
  # The `Id` lines a bug report keeps (not `Machine=`, the player's computer name).
  @id_keys ~w(Program Build Type Address)

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: ["errors.php"]} = conn, _opts) do
    parsers = Plug.Parsers.init(parsers: [:multipart], pass: ["*/*"], length: @max_bytes)

    conn =
      try do
        conn = Plug.Parsers.call(conn, parsers)
        store(conn.body_params)
        conn
      rescue
        e in [Plug.Parsers.RequestTooLargeError, Plug.Parsers.ParseError, Plug.BadRequestError] ->
          Logger.info("[CrashReport] refused: #{Exception.message(e)}")
          conn
      end

    conn |> put_resp_content_type("text/plain") |> send_resp(200, "OK") |> halt()
  end

  def call(conn, _opts), do: conn

  @doc false
  def store(params) when is_map(params) do
    root = ClientFiles.crash_reports_dir()

    cond do
      not Enum.any?(Map.keys(@parts), &Map.has_key?(params, &1)) ->
        :ignored

      count(root) >= @max_reports ->
        Logger.warning("[CrashReport] #{@max_reports} reports kept already: one dropped")
        :full

      true ->
        dir = Path.join([root, hash(params["Id"]), stamp()])
        File.mkdir_p!(dir)

        for {field, file} <- @parts, value = params[field], value != nil do
          case value do
            %Plug.Upload{path: path} -> File.cp!(path, Path.join(dir, file))
            text when is_binary(text) -> File.write!(Path.join(dir, file), text)
            _ -> :ok
          end
        end

        Logger.info("[CrashReport] kept #{Path.relative_to(dir, root)}")
        file_report(params["Id"], Path.relative_to(dir, root))
        {:ok, dir}
    end
  end

  def store(_params), do: :ignored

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
