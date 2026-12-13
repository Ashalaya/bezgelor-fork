defmodule BezgelorCrypto.PacketCryptEquivalenceTest do
  @moduledoc """
  The block-at-a-time `PacketCrypt` must produce the bytes the byte-at-a-time cipher
  (`BezgelorCrypto.PacketCryptReference`, the implementation before the rewrite) produces: on
  derived keys and on hand-made ones (any `key_value`), for empty buffers, lengths that are not
  a multiple of 8 and long buffers. Also a time budget, so the per-byte rebuild of the state
  does not come back.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorCrypto.PacketCryptReference, as: Reference

  @u64 0xFFFFFFFFFFFFFFFF

  defp derived_crypt, do: gen(all(key <- integer(0..@u64), do: PacketCrypt.new(key)))

  # A struct not made by new/1: any 128-byte key and any key_value (also above 64 bits, which
  # the cipher has always cut to its low 64).
  defp raw_crypt do
    gen all(
          key <- binary(length: 128),
          key_value <- integer(0..(1 <<< 70))
        ) do
      %PacketCrypt{key: key, key_value: key_value}
    end
  end

  defp buffer do
    one_of([
      binary(max_length: 40),
      binary(max_length: 600),
      gen(all(n <- integer(0..9), do: n * 8)) |> bind(&binary(length: &1))
    ])
  end

  property "encrypt matches the reference on keys from new/1" do
    check all(crypt <- derived_crypt(), data <- buffer(), max_runs: 300) do
      assert PacketCrypt.encrypt(crypt, data) == Reference.encrypt(crypt, data)
    end
  end

  property "decrypt matches the reference on keys from new/1" do
    check all(crypt <- derived_crypt(), data <- buffer(), max_runs: 300) do
      assert PacketCrypt.decrypt(crypt, data) == Reference.decrypt(crypt, data)
    end
  end

  property "both match the reference on hand-made keys and key values" do
    check all(crypt <- raw_crypt(), data <- buffer(), max_runs: 300) do
      assert PacketCrypt.encrypt(crypt, data) == Reference.encrypt(crypt, data)
      assert PacketCrypt.decrypt(crypt, data) == Reference.decrypt(crypt, data)
    end
  end

  property "decrypt undoes encrypt" do
    check all(crypt <- derived_crypt(), data <- buffer(), max_runs: 200) do
      {:ok, wire} = PacketCrypt.encrypt(crypt, data)
      assert byte_size(wire) == byte_size(data)
      assert PacketCrypt.decrypt(crypt, wire) == {:ok, data}
    end
  end

  test "the lengths around the block size, and empty" do
    crypt = PacketCrypt.new(0x1234_5678_9ABC_DEF0)

    for n <- Enum.to_list(0..40) ++ [255, 256, 257, 1023, 1024, 1025, 4093] do
      data = :crypto.strong_rand_bytes(n)
      assert PacketCrypt.encrypt(crypt, data) == Reference.encrypt(crypt, data), "encrypt #{n}"
      assert PacketCrypt.decrypt(crypt, data) == Reference.decrypt(crypt, data), "decrypt #{n}"
    end

    assert PacketCrypt.encrypt(crypt, <<>>) == {:ok, <<>>}
    assert PacketCrypt.decrypt(crypt, <<>>) == {:ok, <<>>}
  end

  test "a key that is not set up is refused as before" do
    short = %PacketCrypt{key: :binary.copy(<<1>>, 127), key_value: 1}
    assert PacketCrypt.encrypt(short, "abc") == {:error, :invalid_key}
    assert PacketCrypt.decrypt(short, "abc") == {:error, :invalid_key}

    assert PacketCrypt.encrypt(%PacketCrypt{key: nil, key_value: 1}, "abc") ==
             {:error, :invalid_key}

    assert PacketCrypt.encrypt(:nope, "abc") == {:error, :invalid_cipher}
    assert PacketCrypt.decrypt(:nope, "abc") == {:error, :invalid_cipher}
  end

  # The old cipher spent about 0.6 microseconds a byte (a list element and a rebuilt state binary
  # for each byte): 1 MiB took 0.6 s on a loaded 4-core container. A block loop takes a few tens of
  # milliseconds. The budget sits well above the new time and well below the old one.
  @tag :timing
  test "1 MiB goes through each direction within the budget" do
    crypt = PacketCrypt.new(42)
    data = :crypto.strong_rand_bytes(1024 * 1024)

    {enc_us, {:ok, wire}} = :timer.tc(fn -> PacketCrypt.encrypt(crypt, data) end)
    {dec_us, {:ok, ^data}} = :timer.tc(fn -> PacketCrypt.decrypt(crypt, wire) end)

    assert enc_us < 200_000, "encrypt took #{div(enc_us, 1000)} ms"
    assert dec_us < 200_000, "decrypt took #{div(dec_us, 1000)} ms"
  end
end
