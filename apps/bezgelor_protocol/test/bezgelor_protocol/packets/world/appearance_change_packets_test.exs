defmodule BezgelorProtocol.Packets.World.AppearanceChangePacketsTest do
  @moduledoc """
  ClientCharacterAppearanceChange (0x0144), on bytes laid out the way the client packs them
  (one bit stream), and ServerEntityBoneUpdate (0x0931).
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ClientCharacterAppearanceChange, ServerEntityBoneUpdate}

  defp bits(w, value, count), do: PacketWriter.write_bits(w, value, count)

  defp payload(race, sex, labels, values, bones, tokens) do
    w = PacketWriter.new() |> bits(race, 5) |> bits(sex, 2) |> bits(length(labels), 32)
    w = Enum.reduce(labels ++ values, w, &bits(&2, &1, 32))
    w = bits(w, length(bones), 32)
    w = Enum.reduce(bones, w, &PacketWriter.write_float32_bits(&2, &1))
    w |> bits(if(tokens, do: 1, else: 0), 1) |> PacketWriter.to_binary()
  end

  test "reads race, sex, the label and value pairs, the bones and the token flag" do
    data = payload(4, 1, [2, 4, 22], [3, 7, 5], [0.5, -1.25], true)

    assert {:ok,
            %ClientCharacterAppearanceChange{
              race: 4,
              sex: 1,
              labels: [2, 4, 22],
              values: [3, 7, 5],
              bones: [0.5, -1.25],
              use_service_tokens: true
            }} = ClientCharacterAppearanceChange.read(:client_character_appearance_change, data)
  end

  test "no pairs and no bones, paid in credits" do
    data = payload(1, 0, [], [], [], false)

    assert {:ok, %{labels: [], values: [], bones: [], use_service_tokens: false}} =
             ClientCharacterAppearanceChange.read(:client_character_appearance_change, data)
  end

  test "a cut message and a count no client sends are refused" do
    data = payload(1, 0, [2], [3], [0.0], false)

    assert {:error, _} =
             ClientCharacterAppearanceChange.read(
               :client_character_appearance_change,
               binary_part(data, 0, 8)
             )

    huge =
      PacketWriter.new()
      |> bits(1, 5)
      |> bits(0, 2)
      |> bits(1_000_000, 32)
      |> PacketWriter.to_binary()

    assert {:error, :too_many_values} =
             ClientCharacterAppearanceChange.read(:client_character_appearance_change, huge)
  end

  test "ServerEntityBoneUpdate: unit id, count, then the floats" do
    {:ok, w} =
      ServerEntityBoneUpdate.write(
        %ServerEntityBoneUpdate{unit_id: 0x2001, bones: [1.5, 0]},
        PacketWriter.new()
      )

    assert PacketWriter.to_binary(w) ==
             <<0x2001::little-32, 2::little-32, 1.5::little-float-32, 0.0::little-float-32>>
  end

  property "any bytes are read or refused, never a crash" do
    check all(data <- binary(min_length: 0, max_length: 600)) do
      result = ClientCharacterAppearanceChange.read(:client_character_appearance_change, data)

      assert match?({:ok, %ClientCharacterAppearanceChange{}}, result) or
               match?({:error, _}, result)
    end
  end

  property "a well-formed message with any values is read back as sent" do
    check all(
            race <- integer(0..31),
            sex <- integer(0..3),
            pairs <- list_of({integer(0..0xFFFFFFFF), integer(0..0xFFFFFFFF)}, max_length: 30),
            bones <- list_of(float(min: -100.0, max: 100.0), max_length: 70),
            tokens <- boolean()
          ) do
      {labels, values} = Enum.unzip(pairs)
      # The bit stream carries float32: compare against the values as float32 would hold them.
      bones32 =
        for b <- bones,
            do:
              (
                <<v::little-float-32>> = <<b::little-float-32>>
                v
              )

      assert {:ok,
              %{
                race: ^race,
                sex: ^sex,
                labels: ^labels,
                values: ^values,
                use_service_tokens: ^tokens
              } = msg} =
               ClientCharacterAppearanceChange.read(
                 :client_character_appearance_change,
                 payload(race, sex, labels, values, bones, tokens)
               )

      assert msg.bones == bones32
    end
  end
end
