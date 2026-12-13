defmodule BezgelorPortalWeb.ClientIp do
  @moduledoc """
  The address of the visitor behind a LiveView socket, and the key rate limits count it under
  (`rate_limit_key/2`: an IPv6 client by its /64).

  The portal listens on loopback behind Caddy (deploy/caddy-site.tmpl), so the socket's peer is
  always the proxy and every visitor would share one address. Caddy sets `X-Forwarded-For` to the
  real client and overwrites any value the client sent, so when (and only when) the peer is
  loopback the first address of that header is the client. From any other peer the header is
  ignored, since anyone can send it.

  Without this, every visitor counted against one shared bucket: the registration limit of 5 per
  hour was 5 sign-ups per hour for the whole site.
  """

  @doc """
  The client's address of a LiveView, in its `mount/3` (the connect info is there only then).
  `"unknown"` before the socket is connected, when no event can arrive.
  """
  @spec from_socket(Phoenix.LiveView.Socket.t()) :: String.t()
  def from_socket(socket) do
    if Phoenix.LiveView.connected?(socket) do
      from_connect_info(
        Phoenix.LiveView.get_connect_info(socket, :peer_data),
        Phoenix.LiveView.get_connect_info(socket, :x_headers)
      )
    else
      "unknown"
    end
  end

  @doc """
  The client's address as text, from the socket's `:peer_data` and `:x_headers` connect info.
  Returns `"unknown"` when neither gives an address.
  """
  @spec from_connect_info(map() | nil, [{String.t(), String.t()}] | nil) :: String.t()
  def from_connect_info(peer_data, x_headers) do
    peer = peer_address(peer_data)

    case peer do
      nil -> "unknown"
      address -> if loopback?(address), do: forwarded(x_headers) || format(address), else: format(address)
    end
  end

  @doc """
  The key a rate limit counts the client under: its IPv4 address, or the /64 network of its IPv6
  address (`"2001:db8:1:2::/64"`), since one household or host usually holds a whole /64 and
  could otherwise take a fresh address for every attempt. The same keys as the login counts
  (`BezgelorAuth.LoginThrottle.ip_key/1`). `"unknown"` when there is no address.
  """
  @spec rate_limit_key(map() | nil, [{String.t(), String.t()}] | nil) :: String.t()
  def rate_limit_key(peer_data, x_headers) do
    case from_connect_info(peer_data, x_headers) do
      "unknown" -> "unknown"
      address -> BezgelorAuth.LoginThrottle.ip_key(address)
    end
  end

  defp peer_address(%{address: address}) when is_tuple(address), do: address
  defp peer_address(_), do: nil

  defp loopback?({127, _, _, _}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?(_), do: false

  # The first address in X-Forwarded-For, when it parses as an address.
  defp forwarded(x_headers) when is_list(x_headers) do
    with {_, value} <- Enum.find(x_headers, fn {name, _} -> String.downcase(name) == "x-forwarded-for" end),
         first = value |> String.split(",") |> hd() |> String.trim(),
         {:ok, address} <- :inet.parse_address(String.to_charlist(first)) do
      format(address)
    else
      _ -> nil
    end
  end

  defp forwarded(_), do: nil

  defp format(address), do: address |> :inet.ntoa() |> to_string()
end
