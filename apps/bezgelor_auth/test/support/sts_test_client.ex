defmodule BezgelorAuth.Test.StsClient do
  @moduledoc """
  A minimal STS/1.0 client for auth-server integration tests: connects over
  TCP to a listener running `BezgelorAuth.Sts.Connection`, performs the SRP6
  exchange like the WildStar client, and switches to RC4 after KeyData.
  """

  alias BezgelorAuth.Test.Srp6Client
  alias BezgelorCrypto.RC4

  defstruct [:socket, seq: 1, rc4_out: nil, rc4_in: nil, buffer: <<>>]

  @doc "Start an STS listener on a free port; returns `{ref, port}`."
  def start_listener do
    ref = make_ref()

    {:ok, _} =
      :ranch.start_listener(ref, :ranch_tcp, %{socket_opts: [port: 0, ip: {127, 0, 0, 1}]}, BezgelorAuth.Sts.Connection, [])

    {ref, :ranch.get_port(ref)}
  end

  @doc """
  Connect and send /Sts/Connect. `from: {127, 0, 0, n}` picks the client's own address (any
  127.0.0.0/8 address reaches a listener on 127.0.0.1), so a test of per-address limits has an
  address no other test uses.
  """
  def connect(port, opts \\ []) do
    source = if from = opts[:from], do: [ip: from], else: []
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false, packet: :raw] ++ source)
    client = %__MODULE__{socket: socket}
    # /Sts/Connect has no reply
    send_request(client, "/Sts/Connect", "<Connect>\n<ConnType>400</ConnType>\n<Address>127.0.0.1</Address>\n<ProductType>0</ProductType>\n<AppIndex>1</AppIndex>\n<Epoch>1</Epoch>\n<Program>4</Program>\n<Build>16042</Build>\n<Process>1</Process>\n</Connect>\n")
  end

  @doc "Send a request and read the reply: `{client, status, body}`."
  def request(client, uri, body) do
    client = send_request(client, uri, body)
    read_reply(client)
  end

  @doc """
  Log in up to (and including) KeyData. Returns `{client, status, body}` of
  the KeyData reply; on 200 the client has switched to RC4.
  """
  def srp_login(client, email, password) do
    {client, 200, salt, b} = login_start(client, email)
    key_data(client, email, password, salt, b)
  end

  @doc "LoginStart alone: `{client, 200, salt, b}`, or `{client, status, body}` when refused."
  def login_start(client, email) do
    case request(client, "/Auth/LoginStart", "<Request>\n<LoginName>#{email}</LoginName>\n</Request>\n") do
      {client, 200, start} ->
        [_, kd] = Regex.run(~r/<KeyData>([^<]+)<\/KeyData>/, start)
        <<salt_len::little-32, salt::binary-size(salt_len), b_len::little-32, b::binary-size(b_len)>> = Base.decode64!(kd)
        {client, 200, salt, b}

      refused ->
        refused
    end
  end

  @doc "KeyData for the salt and B of an earlier LoginStart: `{client, status, body}`."
  def key_data(client, email, password, salt, b) do
    {a, m1, key} = Srp6Client.respond(email, password, salt, b)
    data = <<byte_size(a)::little-32, a::binary, byte_size(m1)::little-32, m1::binary>>
    {client, status, body} = request(client, "/Auth/KeyData", "<Request>\n<KeyData>#{Base.encode64(data)}</KeyData>\n</Request>\n")

    client = if status == 200, do: %{client | rc4_out: RC4.init(key), rc4_in: RC4.init(key)}, else: client
    {client, status, body}
  end

  def close(%__MODULE__{socket: s}), do: :gen_tcp.close(s)

  @doc "True when the server has closed the connection (nothing more arrives)."
  def closed?(%__MODULE__{socket: s, buffer: <<>>}), do: :gen_tcp.recv(s, 0, 2_000) == {:error, :closed}
  def closed?(%__MODULE__{}), do: false

  defp send_request(client, uri, body) do
    packet = "POST #{uri} STS/1.0\r\nl:#{byte_size(body)}\r\ns:#{client.seq}\r\n\r\n#{body}"

    {packet, client} =
      case client.rc4_out do
        nil ->
          {packet, client}

        rc4 ->
          {enc, rc4} = RC4.encrypt(rc4, packet)
          {enc, %{client | rc4_out: rc4}}
      end

    :ok = :gen_tcp.send(client.socket, packet)
    %{client | seq: client.seq + 1}
  end

  defp read_reply(client) do
    case parse(client.buffer) do
      {:ok, status, body, rest} ->
        {%{client | buffer: rest}, status, body}

      :incomplete ->
        {:ok, data} = :gen_tcp.recv(client.socket, 0, 5_000)

        {data, client} =
          case client.rc4_in do
            nil ->
              {data, client}

            rc4 ->
              {dec, rc4} = RC4.decrypt(rc4, data)
              {dec, %{client | rc4_in: rc4}}
          end

        read_reply(%{client | buffer: client.buffer <> data})
    end
  end

  defp parse(buffer) do
    with [head, rest] <- :binary.split(buffer, "\r\n\r\n"),
         [status_line | headers] <- String.split(head, "\r\n"),
         ["STS/1.0", code | _] <- String.split(status_line, " "),
         len when is_integer(len) <- content_length(headers),
         true <- byte_size(rest) >= len do
      <<body::binary-size(len), remaining::binary>> = rest
      {:ok, String.to_integer(code), body, remaining}
    else
      _ -> :incomplete
    end
  end

  defp content_length(headers) do
    Enum.find_value(headers, fn h ->
      case String.split(h, ":", parts: 2) do
        ["l", v] -> String.to_integer(v)
        _ -> nil
      end
    end)
  end
end
