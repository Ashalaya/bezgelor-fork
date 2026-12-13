defmodule BezgelorAuth.Sts.Packet do
  @moduledoc """
  STS protocol packet parsing and building.

  The STS protocol is HTTP-like but uses `STS/1.0` as the protocol identifier.

  ## Request Format

      METHOD /Path STS/1.0\r\n
      l:123\r\n
      s:1\r\n
      \r\n
      <body>

  ## Response Format

      STS/1.0 200 OK\r\n
      l:123\r\n
      s:1R\r\n
      \r\n
      <body>

  Key headers:
  - `l` - Content length (required)
  - `s` - Sequence number (client sends number, server responds with numberR)
  """

  @protocol "STS/1.0"

  defstruct [
    :method,
    :uri,
    :protocol,
    :headers,
    :body,
    :status_code,
    :status_message
  ]

  @type t :: %__MODULE__{
          method: String.t() | nil,
          uri: String.t() | nil,
          protocol: String.t(),
          headers: map(),
          body: binary(),
          status_code: non_neg_integer() | nil,
          status_message: String.t() | nil
        }

  @doc """
  Parse a client STS request packet from binary data.

  Returns `{:ok, packet, remaining}` or `{:incomplete, data}` if more data needed.

  Returns `{:error, reason}` for a request that can never be served: `:header_too_large` (no
  end to the header section within `:max_header_bytes`, or a longer one), `:body_too_large` (a
  length over `:max_body_bytes`, refused on the header before the body is buffered),
  `:invalid_content_length` (an `l` value that is not a whole number) or
  `:invalid_request_line`. Both limits default to `:infinity`; a peer's requests are always
  parsed with limits (`BezgelorProtocol.ConnectionLimits`, scope `:sts`).
  """
  @spec parse_request(binary(), keyword()) ::
          {:ok, t(), binary()} | {:incomplete, binary()} | {:error, term()}
  def parse_request(data, opts \\ []) do
    max_header = Keyword.get(opts, :max_header_bytes, :infinity)
    max_body = Keyword.get(opts, :max_body_bytes, :infinity)

    case parse_headers(data, max_header) do
      {:ok, request_line, headers, body_and_rest} ->
        with {:ok, method, uri, protocol} <- parse_request_line(request_line),
             {:ok, content_length} <- get_content_length(headers, max_body) do
          case body_and_rest do
            <<body::binary-size(content_length), rest::binary>> ->
              packet = %__MODULE__{
                method: method,
                uri: uri,
                protocol: protocol,
                headers: headers,
                body: body
              }

              {:ok, packet, rest}

            _ ->
              {:incomplete, data}
          end
        end

      {:incomplete, _} ->
        {:incomplete, data}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Build a server STS response packet.
  """
  @spec build_response(non_neg_integer(), String.t(), map(), binary()) :: binary()
  def build_response(status_code, status_message, headers, body) do
    # NexusForever adds trailing newline to body
    body_with_newline = body <> "\n"

    # Add required headers (length includes trailing newline)
    headers = headers
    |> Map.put("l", Integer.to_string(byte_size(body_with_newline)))

    # Build header lines
    header_lines = Enum.map(headers, fn {k, v} -> "#{k}:#{v}" end)
    |> Enum.join("\r\n")

    # Build full response
    # Note: NexusForever uses double space before status message: "STS/1.0 200  OK"
    "#{@protocol} #{status_code}  #{status_message}\r\n#{header_lines}\r\n\r\n#{body_with_newline}"
  end

  @doc """
  Build an OK response with sequence number.
  """
  @spec ok_response(String.t(), binary()) :: binary()
  def ok_response(sequence, body) do
    build_response(200, "OK", %{"s" => "#{sequence}R"}, body)
  end

  @doc """
  Build an error response.

  For STS protocol, errors include an XML body with error code.
  The client uses these codes to display appropriate messages:
  - 3002: InvalidAccountNameOrPassword (shows "bad credentials" message)
  """
  @spec error_response(String.t(), non_neg_integer(), String.t()) :: binary()
  def error_response(sequence, status_code, message) do
    # Map HTTP status to STS error codes that the client understands
    error_response(sequence, status_code, message, sts_error_code(status_code, message))
  end

  @doc """
  An error response with an explicit STS error code. The client turns the
  code into one of its own texts (it ignores the `text` attribute), e.g. at
  LoginFinish 3023 shows "This account is currently suspended" (text 588395);
  see `docs/research/2026-10-11-game-2fa.md` for the table.
  """
  @spec error_response(String.t(), non_neg_integer(), String.t(), non_neg_integer()) :: binary()
  def error_response(sequence, status_code, message, error_code) do
    build_response(status_code, message, %{"s" => "#{sequence}R"}, error_body(error_code))
  end

  # STS Error codes (from NexusForever ErrorCode.cs)
  @error_invalid_credentials 3002

  defp sts_error_code(401, _message), do: @error_invalid_credentials
  defp sts_error_code(403, _message), do: @error_invalid_credentials
  defp sts_error_code(_status, _message), do: 0

  defp error_body(0), do: ""
  defp error_body(code) do
    # Format matches NexusForever ServerErrorMessage
    "<Error code=\"#{code}\" server=\"0\" module=\"0\" line=\"0\" text=\"0\"/>"
  end

  # Private functions

  defp parse_headers(data, max_header) do
    case :binary.split(data, "\r\n\r\n") do
      [header_section, body_and_rest] ->
        if over?(byte_size(header_section), max_header) do
          {:error, :header_too_large}
        else
          [request_line | header_lines] = String.split(header_section, "\r\n")

          headers = header_lines
          |> Enum.reduce(%{}, fn line, acc ->
            case String.split(line, ":", parts: 2) do
              [key, value] -> Map.put(acc, key, value)
              _ -> acc
            end
          end)

          {:ok, request_line, headers, body_and_rest}
        end

      # Up to three bytes past the limit may be the start of the blank line that ends it.
      [_incomplete] ->
        if over?(byte_size(data), max_header, 3),
          do: {:error, :header_too_large},
          else: {:incomplete, data}
    end
  end

  defp over?(size, max, slack \\ 0)
  defp over?(_size, :infinity, _slack), do: false
  defp over?(size, max, slack), do: size > max + slack

  defp parse_request_line(line) do
    case String.split(line, " ", parts: 3) do
      [method, uri, protocol] ->
        {:ok, method, uri, protocol}

      _ ->
        {:error, :invalid_request_line}
    end
  end

  defp get_content_length(headers, max_body) do
    case Map.get(headers, "l") do
      nil ->
        {:ok, 0}

      value ->
        case Integer.parse(value) do
          {length, ""} when length >= 0 ->
            if over?(length, max_body), do: {:error, :body_too_large}, else: {:ok, length}

          _ ->
            {:error, :invalid_content_length}
        end
    end
  end
end
