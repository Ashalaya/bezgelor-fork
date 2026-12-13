defmodule BezgelorPortalWeb.WindowsLauncherTest do
  use BezgelorPortalWeb.ConnCase, async: true

  alias BezgelorPortal.WindowsLauncher

  # The Windows launcher is downloaded from the site, not from GitHub: the bytes served are the file
  # `tools/Bezgelor Launcher.bat` as it is in the repository.

  @repo_file Path.expand("../../../../../tools/Bezgelor Launcher.bat", __DIR__)

  test "the launcher is available from the repository source" do
    assert WindowsLauncher.available?()
    assert {:ok, bat} = WindowsLauncher.bytes()
    assert bat =~ "WildStar64.exe"
    assert bat =~ "bezgelor.com"
  end

  test "the launcher sets back the Patch file times before it starts the game, in the PowerShell part after exit /b" do
    {:ok, bat} = WindowsLauncher.bytes()
    # a batch file: CRLF line ends, plain ASCII (cmd reads it in the console's code page)
    assert bat =~ "\r\n" and not (bat =~ ~r/[^\r]\n/)
    assert String.printable?(bat) and bat == for(<<c <- bat>>, c < 128, into: "", do: <<c>>)
    [cmd, ps] = String.split(bat, "\r\n#BEZGELOR#\r\n", parts: 2)
    assert cmd =~ ~r/^@echo off\r\ncd \/d "[^"]+\\Client64"\r\n/
    assert cmd =~ "exit /b"
    assert ps =~ "Patch.index" and ps =~ "LastWriteTimeUtc = $listed"
    assert String.contains?(ps, "Repair-PatchTimes") and String.contains?(ps, "CreateProcess")
  end

  test "the download is exactly the file in the repository", %{conn: conn} do
    conn = get(conn, "/downloads/bezgelor-launcher.bat")
    body = response(conn, 200)

    assert body == File.read!(@repo_file)
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "attachment"
    # the name is percent-encoded in the header; a browser saves it as the decoded name
    assert URI.decode(disposition) =~ "Bezgelor Launcher.bat"
    assert [sha] = get_resp_header(conn, "x-checksum-sha256")
    assert sha == :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
  end

  test "the download page links the launcher on the site and not on GitHub", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    assert html =~ ~s(href="/downloads/bezgelor-launcher.bat")
    refute html =~ "raw/main/tools/"
  end
end
