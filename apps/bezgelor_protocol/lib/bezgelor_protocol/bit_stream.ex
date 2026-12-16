defmodule BezgelorProtocol.BitStream do
  @moduledoc """
  Reads a message's fields in one call, for the programs that read server messages
  (`BezgelorProtocol.ServerMessages`). The packing is `BezgelorProtocol.PacketReader`'s: bits from the lowest
  up, no alignment.

      {[guid, dead?, reason], rest} = take(new(payload), [32, :flag, 5])

  A field is a number of bits (an unsigned integer), `:float`, `:half` (16 bits), `:vector`, `:half_vector`,
  `:flag` (a boolean), `:string` (the wide string) or `{:skip, bits}`, which gives nothing back. A message that
  ends early throws `:eof`.

  Unlike `PacketReader` it loads several bytes at a time: a bot reads every movement in view.
  """

  import Bitwise

  # What is left of the message, the bits loaded and not read yet, and how many they are (always under 8).
  @type t :: {binary(), non_neg_integer(), 0..7}
  @type field ::
          pos_integer()
          | :float
          | :half
          | :vector
          | :half_vector
          | :flag
          | :string
          | {:skip, non_neg_integer()}

  @spec new(binary()) :: t()
  def new(data) when is_binary(data), do: {data, 0, 0}

  @spec take(t(), [field()]) :: {[term()], t()}
  def take(stream, fields), do: take(fields, stream, [])

  defp take([], stream, acc), do: {Enum.reverse(acc), stream}

  defp take([{:skip, 0} | fields], stream, acc), do: take(fields, stream, acc)
  defp take([{:skip, n} | fields], stream, acc), do: take(fields, skip(stream, n), acc)

  defp take([field | fields], stream, acc) do
    {value, stream} = read(stream, field)
    take(fields, stream, [value | acc])
  end

  @doc "Read one field."
  @spec read(t(), field()) :: {term(), t()}
  def read(stream, bits) when is_integer(bits), do: bits(stream, bits)

  def read(stream, :flag) do
    {value, stream} = bits(stream, 1)
    {value == 1, stream}
  end

  def read(stream, :float) do
    {value, stream} = bits(stream, 32)
    {float(<<value::32>>), stream}
  end

  def read(stream, :half) do
    {value, stream} = bits(stream, 16)
    {half(<<value::16>>), stream}
  end

  def read(stream, :vector), do: vector(stream, :float)
  def read(stream, :half_vector), do: vector(stream, :half)

  def read(stream, :string) do
    {long?, stream} = bits(stream, 1)
    {length, stream} = bits(stream, if(long? == 1, do: 15, else: 7))

    if length == 0 do
      {"", stream}
    else
      {value, stream} = bits(stream, length * 16)

      text =
        :unicode.characters_to_binary(
          <<value::little-size(length * 16)>>,
          {:utf16, :little},
          :utf8
        )

      {if(is_binary(text), do: text, else: ""), stream}
    end
  end

  @doc "Read `count` things with `fun`, which takes the stream and returns `{thing, stream}`."
  @spec many(t(), non_neg_integer(), (t() -> {term(), t()})) :: {[term()], t()}
  def many(stream, count, fun),
    do: Enum.map_reduce(1..count//1, stream, fn _, stream -> fun.(stream) end)

  defp vector(stream, kind) do
    {x, stream} = read(stream, kind)
    {y, stream} = read(stream, kind)
    {z, stream} = read(stream, kind)
    {{x, y, z}, stream}
  end

  # Infinity and not-a-number have no Elixir float; nothing a bot reads means them.
  defp float(<<value::float-32>>), do: value
  defp float(_), do: 0.0
  defp half(<<value::float-16>>), do: value
  defp half(_), do: 0.0

  defp bits({data, held, n}, count) when count <= n,
    do: {held &&& (1 <<< count) - 1, {data, held >>> count, n - count}}

  defp bits({data, held, n}, count) do
    bytes = (count - n + 7) >>> 3

    case data do
      <<loaded::little-size(bytes)-unit(8), data::binary>> ->
        all = held ||| loaded <<< n
        {all &&& (1 <<< count) - 1, {data, all >>> count, n + bytes * 8 - count}}

      _ ->
        throw(:eof)
    end
  end

  # Whole bytes are passed over, not loaded.
  defp skip({_, _, n} = stream, count) when count <= n, do: elem(bits(stream, count), 1)

  defp skip({data, _held, n}, count) do
    bytes = (count - n) >>> 3
    rest = count - n - bytes * 8

    case data do
      <<_::binary-size(bytes), data::binary>> when rest == 0 -> {data, 0, 0}
      <<_::binary-size(bytes), data::binary>> -> elem(bits({data, 0, 0}, rest), 1)
      _ -> throw(:eof)
    end
  end
end
