defmodule BezgelorPortalWeb.StoreBannerController do
  @moduledoc """
  The store banners the game client fetches (#2071): the in-game store's front page and the welcome window.

  The client's realm row names a base URL (`storeBannerDataUrlTemplate`, seen on the wire as
  `http://<host>/banners/`). The client asks for `<base>data.json` with a HEAD (it sizes the download from
  `Content-Length`) and then a GET with a `Range` header; any 2xx is accepted. For each banner it then fetches
  `<base>uploads/<path>` the same way. It sends no `User-Agent` and accepts `text/*` and
  `application/octet-stream`; pictures are served whatever it accepts.

    * `GET /banners/data.json`: `banners/data.json` from the server's data folder
      (`BezgelorPortal.ClientFiles`). Without one, `[]`: the client shows no banner and logs no error.
    * `GET /banners/uploads/<file>`: a picture from `banners/uploads/`, `.png`, `.jpg`, `.jpeg` or `.tga`
      (the client takes the format from the extension). Anything else, or a missing file, is a 404.

  A `Range: bytes=<start>-<end>` request inside the file gets a 206 with that part; any other request the
  whole file (200). HEAD is GET without the body (`Plug.Head`). The file's format is in
  `docs/community/self-hosting/README.md` ("Store banners and crash reports") and #2071.
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorPortal.ClientFiles

  @empty "[]"
  @picture ~r/\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\.(png|jpg|jpeg|tga)\z/i
  @types %{"png" => "image/png", "jpg" => "image/jpeg", "jpeg" => "image/jpeg", "tga" => "image/x-tga"}

  def data(conn, _params) do
    path = Path.join(ClientFiles.banners_dir(), "data.json")
    conn = put_resp_content_type(conn, "application/json", "utf-8")

    if File.regular?(path), do: send_ranged_file(conn, path), else: send_ranged(conn, @empty)
  end

  def upload(conn, %{"file" => file}) do
    path = Path.join([ClientFiles.banners_dir(), "uploads", file])

    if Regex.match?(@picture, file) and File.regular?(path) do
      ext = file |> Path.extname() |> String.trim_leading(".") |> String.downcase()

      conn
      |> put_resp_content_type(Map.fetch!(@types, ext), nil)
      |> send_ranged_file(path)
    else
      send_resp(conn, :not_found, "No such banner picture.")
    end
  end

  defp send_ranged_file(conn, path) do
    %{size: size} = File.stat!(path)

    case range(conn, size) do
      {first, last} ->
        conn
        |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
        |> send_file(206, path, first, last - first + 1)

      nil ->
        send_file(conn, 200, path)
    end
  end

  defp send_ranged(conn, body) do
    size = byte_size(body)

    case range(conn, size) do
      {first, last} ->
        conn
        |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
        |> send_resp(206, binary_part(body, first, last - first + 1))

      nil ->
        send_resp(conn, 200, body)
    end
  end

  # One `bytes=<first>-<last>` (or `<first>-`) range inside a file of `size` bytes, or nil (the whole file).
  defp range(conn, size) do
    with [header] <- get_req_header(conn, "range"),
         [_, first, last] <- Regex.run(~r/\Abytes=(\d+)-(\d*)\z/, String.trim(header)),
         first = String.to_integer(first),
         last = if(last == "", do: size - 1, else: min(String.to_integer(last), size - 1)),
         true <- first <= last do
      {first, last}
    else
      _ -> nil
    end
  end
end
