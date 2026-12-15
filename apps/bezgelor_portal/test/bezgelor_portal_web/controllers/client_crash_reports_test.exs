defmodule BezgelorPortalWeb.ClientCrashReportsTest do
  @moduledoc """
  The crash reports the game client sends (`POST /errors.php`, #2072): their files under the server's data folder
  (`BezgelorPortal.ClientFiles`, `$XDG_DATA_HOME/bezgelor`) and the bug report each crash files, by the client's
  system identity. Changes the environment, so not async.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import Ecto.Query

  alias BezgelorDb.{BugReports, Repo}
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.ClientFiles

  setup tags do
    :ok = BezgelorDb.DataCase.checkout_sandbox(tags)

    home = Path.join(System.tmp_dir!(), "client-files-#{System.unique_integer([:positive])}")
    File.mkdir_p!(home)
    previous = System.get_env("XDG_DATA_HOME")
    System.put_env("XDG_DATA_HOME", home)

    on_exit(fn ->
      if previous, do: System.put_env("XDG_DATA_HOME", previous), else: System.delete_env("XDG_DATA_HOME")
      File.rm_rf!(home)
    end)

    :ok
  end

  defp upload(name, body) do
    path = Path.join(System.tmp_dir!(), "#{name}-#{System.unique_integer([:positive])}")
    File.write!(path, body)
    %Plug.Upload{path: path, filename: name, content_type: "application/octet-stream"}
  end

  @id "Program=WildStar64\r\nBuild=16042\r\nType=FatalError\r\nAddress=0x1400\r\nHash=AB12cd/../34\r\nMachine=X\r\n"

  defp crash_reports, do: Repo.all(from(r in BugReport, where: r.source == "client_crash", order_by: r.id))

  test "a report is kept by its hash, with its four parts, and answered 200", %{conn: conn} do
    conn =
      post(conn, "/errors.php", %{
        "Id" => @id,
        "Info" => upload("info", "stack"),
        "Dump" => upload("dump", "MDMP"),
        "Log" => upload("log", "log lines")
      })

    assert conn.status == 200
    assert conn.halted

    [report] = Path.wildcard(Path.join([ClientFiles.crash_reports_dir(), "AB12cd34", "*"]))
    assert File.read!(Path.join(report, "id.txt")) == @id
    assert File.read!(Path.join(report, "info.txt")) == "stack"
    assert File.read!(Path.join(report, "dump.dmp")) == "MDMP"
    assert File.read!(Path.join(report, "log.txt")) == "log lines"
  end

  test "a post with none of the parts keeps nothing, files nothing and is still answered", %{conn: conn} do
    assert post(conn, "/errors.php", %{"other" => "x"}).status == 200
    refute File.exists?(ClientFiles.crash_reports_dir())
    assert crash_reports() == []
  end

  test "a crash files one bug report by the client's system identity, without the machine name", %{conn: conn} do
    assert post(conn, "/errors.php", %{"Id" => @id, "Info" => upload("info", "stack")}).status == 200

    [report] = crash_reports()
    assert report.account_id == BugReport.client_account_id()
    assert report.character_id == nil
    assert report.area == "other"
    assert report.status == "received"
    assert report.description == "Client crash: FatalError at 0x1400 in WildStar64, build 16042."

    crash = report.context["client_crash"]
    assert crash["hash"] == "AB12cd34"
    assert crash["reports"] == 1
    assert [dir] = crash["dirs"]
    assert File.dir?(Path.join(ClientFiles.crash_reports_dir(), dir))
    refute Map.has_key?(crash, "machine")
    refute inspect(report.context) =~ "Machine"
  end

  test "the same crash again joins its open report; another crash, or a closed one, files a new one", %{conn: conn} do
    assert post(conn, "/errors.php", %{"Id" => @id}).status == 200
    assert post(build_conn(), "/errors.php", %{"Id" => @id}).status == 200

    [report] = crash_reports()
    assert report.context["client_crash"]["reports"] == 2
    assert length(report.context["client_crash"]["dirs"]) == 2

    other = String.replace(@id, "Hash=AB12cd/../34", "Hash=FFEE")
    assert post(build_conn(), "/errors.php", %{"Id" => other}).status == 200
    assert length(crash_reports()) == 2

    {:ok, _} = BugReports.update(report, %{status: "fixed"})
    assert post(build_conn(), "/errors.php", %{"Id" => @id}).status == 200
    assert [%{id: id}, _, %{context: %{"client_crash" => %{"reports" => 1}}}] = crash_reports()
    assert id == report.id
  end

  test "crash reports are not a player's: in no list and under no rate limit", %{conn: conn} do
    assert post(conn, "/errors.php", %{"Id" => @id}).status == 200
    account = BugReport.client_account_id()

    assert BugReports.list_for_account(account) == []
    assert BugReports.count_since(account, ~U[2000-01-01 00:00:00Z]) == 0
    assert BugReports.count_addon_errors_since(account, ~U[2000-01-01 00:00:00Z]) == 0
  end
end
