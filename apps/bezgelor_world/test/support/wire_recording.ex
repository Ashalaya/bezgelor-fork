defmodule BezgelorWorld.WireRecording do
  @moduledoc """
  A session's messages as JSON lines, written by `BezgelorWorld.TestClient` when a test
  asks for it (`TestClient.connect(port, record: path)`) and read back by
  `BezgelorWorld.WireReplay`. Test-only and off by default. The format is specified in
  `docs/design/replayable-sessions.md`; the idea and its first format come from
  Genesis Prime (Jim Daily), reimplemented here.

      {"format":1,"kind":"bezgelor-wire","server":"world","client_build":16042,"scenario":"..."}
      {"seq":1,"at_ms":0,"from":"server","opcode":..,"name":"server_hello","hex":"..."}
      {"seq":2,"at_ms":3,"from":"client","opcode":..,"name":"client_hello_realm","redacted":"credentials"}
      {"seq":3,"at_ms":4,"from":"client","opcode":..,"name":"client_character_list","hex":""}
      {"seq":9,"at_ms":20,"from":"client","opcode":..,"name":"server0635","hex":"..","auto":true}
      {"seq":12,"at_ms":31,"closed":"client"}

  A line holds a message body inside the encryption wrapper (never the encrypted frame,
  which needs the session key to read). Secrets are never written:

  * a message in `@redacted` (ClientHelloRealm: account id, session key, email) is written
    without its body;
  * every secret the recorder was given (`add_secrets/2`: the session key and the email)
    is looked for in each body before it is written, as raw bytes, UTF-8, UTF-16LE and
    hex text, at every bit offset (the protocol packs fields without byte alignment). A
    match raises instead of writing the line.
  """

  import Bitwise

  @format 1
  @kind "bezgelor-wire"
  @client_build 16042

  # Messages written without their body, and why.
  @redacted %{client_hello_realm: "credentials"}

  defstruct io: nil, path: nil, seq: 0, started_ms: 0, secrets: [], events: []

  @type event :: %{
          required(:seq) => pos_integer(),
          optional(:from) => :client | :server,
          optional(:opcode) => non_neg_integer(),
          optional(:name) => atom() | nil,
          optional(:payload) => binary() | nil,
          optional(:redacted) => String.t(),
          optional(:auto) => boolean(),
          optional(:closed) => :client | :server,
          optional(:at_ms) => non_neg_integer()
        }

  @type t :: %__MODULE__{}

  @doc "Open a recording at `path` and write its header."
  @spec open(Path.t(), keyword()) :: t()
  def open(path, opts \\ []) do
    File.mkdir_p!(Path.dirname(path))
    io = File.open!(path, [:write, :utf8])

    header = %{
      format: @format,
      kind: @kind,
      server: Keyword.get(opts, :server, "world"),
      client_build: @client_build,
      scenario: Keyword.get(opts, :scenario, "")
    }

    IO.write(io, JSON.encode!(header) <> "\n")
    %__MODULE__{io: io, path: path, started_ms: System.monotonic_time(:millisecond)}
  end

  @doc "Secrets the recorder must never write (binaries, such as a session key or an email)."
  @spec add_secrets(t(), [binary()]) :: t()
  def add_secrets(recorder, secrets),
    do: %{recorder | secrets: Enum.uniq(recorder.secrets ++ secrets)}

  @doc """
  Write one message. `from` is `:client` or `:server`; `name` the opcode's name (nil when
  the opcode has none); `auto: true` marks a client message the test client sent on its own.
  """
  @spec message(t(), :client | :server, non_neg_integer(), atom() | nil, binary(), keyword()) ::
          t()
  def message(recorder, from, opcode, name, payload, opts \\ []) do
    seq = recorder.seq + 1

    event =
      %{seq: seq, at_ms: at_ms(recorder), from: from, opcode: opcode, name: name}
      |> body(name, payload, recorder.secrets)
      |> then(&if Keyword.get(opts, :auto, false), do: Map.put(&1, :auto, true), else: &1)

    write(recorder, event)
  end

  @doc "Write the closing line (`by` is the side that closed) and close the file."
  @spec close(t(), :client | :server) :: t()
  def close(%{io: nil} = recorder, _by), do: recorder

  def close(recorder, by) do
    recorder = write(recorder, %{seq: recorder.seq + 1, at_ms: at_ms(recorder), closed: by})
    File.close(recorder.io)
    %{recorder | io: nil}
  end

  @doc "The events written so far, oldest first."
  @spec events(t()) :: [event()]
  def events(recorder), do: Enum.reverse(recorder.events)

  @doc "Read a recording: its header (string keys) and its events (as `message/6` takes them)."
  @spec read!(Path.t()) :: {map(), [event()]}
  def read!(path) do
    [header | lines] = path |> File.read!() |> String.split("\n", trim: true)
    header = JSON.decode!(header)

    unless header["format"] == @format and header["kind"] == @kind,
      do:
        raise(
          ArgumentError,
          "#{path}: not a #{@kind} recording of format #{@format}: #{inspect(header)}"
        )

    {header, Enum.map(lines, &(&1 |> JSON.decode!() |> decode_event()))}
  end

  @doc """
  Whether `payload` holds any of `secrets`: as raw bytes, UTF-8, UTF-16LE or hex text
  (upper or lower case), starting at any bit (the client reads bit fields lowest bit
  first, so a field can start anywhere in a byte).
  """
  @spec leaks?(binary(), [binary()]) :: boolean()
  def leaks?(payload, secrets) do
    needles = Enum.flat_map(secrets, &encodings/1)

    needles != [] and
      Enum.any?(0..7, fn shift ->
        :binary.match(shift_bits(payload, shift), needles) != :nomatch
      end)
  end

  # -- writing --

  defp body(event, name, payload, secrets) do
    case Map.fetch(@redacted, name) do
      {:ok, reason} ->
        Map.put(event, :redacted, reason)

      :error ->
        if leaks?(payload, secrets) do
          raise "refusing to record #{inspect(name)}: its body holds a secret the recorder was given"
        end

        Map.put(event, :payload, payload)
    end
  end

  defp write(%{io: nil} = recorder, _event), do: recorder

  defp write(recorder, event) do
    IO.write(recorder.io, JSON.encode!(encode_event(event)) <> "\n")
    %{recorder | seq: event.seq, events: [event | recorder.events]}
  end

  defp at_ms(recorder), do: System.monotonic_time(:millisecond) - recorder.started_ms

  defp encode_event(%{closed: by} = event), do: %{seq: event.seq, at_ms: event.at_ms, closed: by}

  defp encode_event(event) do
    line = %{
      seq: event.seq,
      at_ms: event.at_ms,
      from: event.from,
      opcode: event.opcode,
      name: event.name
    }

    line =
      case event do
        %{redacted: reason} -> Map.put(line, :redacted, reason)
        %{payload: payload} -> Map.put(line, :hex, Base.encode16(payload, case: :lower))
      end

    if event[:auto], do: Map.put(line, :auto, true), else: line
  end

  # -- reading --

  defp decode_event(%{"closed" => by} = line),
    do: %{seq: line["seq"], at_ms: line["at_ms"], closed: String.to_existing_atom(by)}

  defp decode_event(line) do
    event = %{
      seq: line["seq"],
      at_ms: line["at_ms"],
      from: String.to_existing_atom(line["from"]),
      opcode: line["opcode"],
      name: line["name"] && String.to_existing_atom(line["name"]),
      auto: line["auto"] == true
    }

    case line do
      %{"redacted" => reason} -> Map.put(event, :redacted, reason)
      %{"hex" => hex} -> Map.put(event, :payload, Base.decode16!(hex, case: :mixed))
    end
  end

  # -- secret search --

  defp encodings(secret) do
    utf16 =
      case :unicode.characters_to_binary(secret, :utf8, {:utf16, :little}) do
        bin when is_binary(bin) -> [bin]
        _ -> []
      end

    [secret, Base.encode16(secret), Base.encode16(secret, case: :lower) | utf16]
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  # The payload read from bit `shift` on, lowest bit first, as bytes: a field that starts
  # at bit 8 * n + shift starts at byte n of the result.
  defp shift_bits(payload, 0), do: payload

  defp shift_bits(payload, shift) do
    size = byte_size(payload) * 8
    value = :binary.decode_unsigned(payload, :little) >>> shift
    bytes = div(size - shift, 8)
    if bytes <= 0, do: <<>>, else: <<value::little-size(bytes * 8)>>
  end
end
