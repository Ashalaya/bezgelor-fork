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

  The plug runs before `Plug.Parsers`, so a report may be larger than the site's forms: at most
  #{div(64_000_000, 1_000_000)} MB. At most 1,000 reports are kept; past that a report is answered and
  dropped, so an anonymous sender cannot fill the disk.
  """
  @behaviour Plug

  import Plug.Conn

  require Logger

  alias BezgelorPortal.ClientFiles

  @max_bytes 64_000_000
  @max_reports 1_000
  @parts %{"Id" => "id.txt", "Info" => "info.txt", "Dump" => "dump.dmp", "Log" => "log.txt"}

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
        {:ok, dir}
    end
  end

  def store(_params), do: :ignored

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
