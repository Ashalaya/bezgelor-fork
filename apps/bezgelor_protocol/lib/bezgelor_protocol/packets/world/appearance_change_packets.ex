defmodule BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange do
  @moduledoc """
  ClientCharacterAppearanceChange (0x0144): the player saves a new look at a stylist
  (the CharacterCustomization window's commit, `CommitCustomizationChanges`). NexusForever
  layout, read as one bit stream:

  ```
  Race 5, Sex 2, CustomisationCount u32, Labels u32[count], Values u32[count],
  BoneCount u32, Bones f32[BoneCount], UseServiceTokens bool
  ```
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct race: 0, sex: 0, labels: [], values: [], bones: [], use_service_tokens: false

  @type t :: %__MODULE__{
          race: non_neg_integer(),
          sex: non_neg_integer(),
          labels: [non_neg_integer()],
          values: [non_neg_integer()],
          bones: [float()],
          use_service_tokens: boolean()
        }

  # More than any client sends (the creation screen's limits); a larger count is a broken
  # or hostile message, refused before reading it.
  @max_count 256

  @impl true
  def opcode, do: :client_character_appearance_change

  @doc "Read `payload` (the reader `BezgelorWorld.Appearance.Session.run/5` calls)."
  @spec read(atom(), binary()) :: {:ok, t()} | {:error, term()}
  def read(:client_character_appearance_change, payload) do
    case read(PacketReader.new(payload)) do
      {:ok, message, _reader} -> {:ok, message}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def read(reader) do
    with {:ok, race, reader} <- PacketReader.read_bits(reader, 5),
         {:ok, sex, reader} <- PacketReader.read_bits(reader, 2),
         {:ok, count, reader} <- PacketReader.read_bits(reader, 32),
         :ok <- check_count(count),
         {:ok, labels, reader} <- read_uint32s(reader, count),
         {:ok, values, reader} <- read_uint32s(reader, count),
         {:ok, bone_count, reader} <- PacketReader.read_bits(reader, 32),
         :ok <- check_count(bone_count),
         {:ok, bones, reader} <- read_floats(reader, bone_count),
         {:ok, tokens, reader} <- PacketReader.read_bits(reader, 1) do
      {:ok,
       %__MODULE__{
         race: race,
         sex: sex,
         labels: labels,
         values: values,
         bones: bones,
         use_service_tokens: tokens == 1
       }, reader}
    end
  end

  defp check_count(count) when count <= @max_count, do: :ok
  defp check_count(_count), do: {:error, :too_many_values}

  defp read_uint32s(reader, count), do: read_many(reader, count, &{:ok, &1})

  defp read_floats(reader, count) do
    read_many(reader, count, fn bits ->
      case <<bits::little-unsigned-32>> do
        <<value::little-float-32>> -> {:ok, value}
        _nan_or_infinity -> {:error, :invalid_float}
      end
    end)
  end

  defp read_many(reader, count, convert) do
    Enum.reduce_while(1..count//1, {:ok, [], reader}, fn _, {:ok, acc, reader} ->
      with {:ok, bits, reader} <- PacketReader.read_bits(reader, 32),
           {:ok, value} <- convert.(bits) do
        {:cont, {:ok, [value | acc], reader}}
      else
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, acc, reader} -> {:ok, Enum.reverse(acc), reader}
      error -> error
    end
  end
end

defmodule BezgelorProtocol.Packets.World.ServerEntityBoneUpdate do
  @moduledoc """
  ServerEntityBoneUpdate (0x0931): an entity's face and body sliders changed (NexusForever
  `AppearanceManager.UpdateBones`, sent to the player and everyone who sees it).
  Layout: `UnitId u32, BoneCount u32, Bones f32[BoneCount]`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, bones: []

  @type t :: %__MODULE__{unit_id: non_neg_integer(), bones: [float()]}

  @impl true
  def opcode, do: :server_entity_bone_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(p.unit_id, 32)
      |> PacketWriter.write_bits(length(p.bones), 32)

    {:ok, Enum.reduce(p.bones, writer, &PacketWriter.write_float32_bits(&2, &1 * 1.0))}
  end
end
