defmodule BezgelorPortalWeb.ClientWebEndpointsTest do
  @moduledoc """
  What the game client itself fetches from or sends to the website: the store banners (`/banners/`, #2071) and
  the crash reports (`POST /errors.php`, #2072). Their files are under the server's data folder
  (`BezgelorPortal.ClientFiles`, `$XDG_DATA_HOME/bezgelor`). Changes the environment, so not async.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :no_client_data

  alias BezgelorPortal.ClientFiles

  setup do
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

  describe "store banners" do
    test "with no data.json the client gets an empty list, which shows no banner", %{conn: conn} do
      conn = get(conn, "/banners/data.json")
      assert conn.status == 200
      assert conn.resp_body == "[]"
      assert ["application/json" <> _] = get_resp_header(conn, "content-type")
    end

    # (The size, Content-Length, is the web server's: Plug's test adapter does not set it.)
    test "HEAD gives no body; a range gives that part (206)", %{conn: conn} do
      dir = ClientFiles.banners_dir()
      File.mkdir_p!(dir)
      json = ~s([{"id": 1, "location": "0", "path": "welcome.png", "type": "6"}])
      File.write!(Path.join(dir, "data.json"), json)

      head = head(conn, "/banners/data.json")
      assert head.status == 200
      assert head.resp_body == ""

      ranged = build_conn() |> put_req_header("range", "bytes=0-#{byte_size(json) - 1}") |> get("/banners/data.json")
      assert ranged.status == 206
      assert ranged.resp_body == json
      assert get_resp_header(ranged, "content-range") == ["bytes 0-#{byte_size(json) - 1}/#{byte_size(json)}"]

      part = build_conn() |> put_req_header("range", "bytes=1-4") |> get("/banners/data.json")
      assert part.status == 206 and part.resp_body == binary_part(json, 1, 4)
    end

    test "pictures come from uploads/, by a safe name and a format the client loads", %{conn: conn} do
      uploads = Path.join(ClientFiles.banners_dir(), "uploads")
      File.mkdir_p!(uploads)
      File.write!(Path.join(uploads, "welcome.png"), "PNGDATA")
      File.write!(Path.join(uploads, "notes.txt"), "no")

      picture = get(conn, "/banners/uploads/welcome.png")
      assert picture.status == 200 and picture.resp_body == "PNGDATA"
      assert ["image/png" <> _] = get_resp_header(picture, "content-type")

      assert get(build_conn(), "/banners/uploads/notes.txt").status == 404
      assert get(build_conn(), "/banners/uploads/missing.png").status == 404
      assert get(build_conn(), "/banners/uploads/..%2Fdata.json").status == 404
    end
  end

  describe "crash reports" do
    defp upload(name, body) do
      path = Path.join(System.tmp_dir!(), "#{name}-#{System.unique_integer([:positive])}")
      File.write!(path, body)
      %Plug.Upload{path: path, filename: name, content_type: "application/octet-stream"}
    end

    test "a report is kept by its hash, with its four parts, and answered 200", %{conn: conn} do
      id = "Program=WildStar64\r\nBuild=16042\r\nType=FatalError\r\nAddress=0x1400\r\nHash=AB12cd/../34\r\nMachine=X\r\n"

      conn =
        post(conn, "/errors.php", %{
          "Id" => id,
          "Info" => upload("info", "stack"),
          "Dump" => upload("dump", "MDMP"),
          "Log" => upload("log", "log lines")
        })

      assert conn.status == 200
      assert conn.halted

      [report] = Path.wildcard(Path.join([ClientFiles.crash_reports_dir(), "AB12cd34", "*"]))
      assert File.read!(Path.join(report, "id.txt")) == id
      assert File.read!(Path.join(report, "info.txt")) == "stack"
      assert File.read!(Path.join(report, "dump.dmp")) == "MDMP"
      assert File.read!(Path.join(report, "log.txt")) == "log lines"
    end

    test "a post with none of the parts keeps nothing and is still answered", %{conn: conn} do
      assert post(conn, "/errors.php", %{"other" => "x"}).status == 200
      refute File.exists?(ClientFiles.crash_reports_dir())
    end
  end
end
