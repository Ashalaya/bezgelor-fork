defmodule BezgelorProtocol.Packets.World.ServerHazardList do
  @moduledoc """
  ServerHazardList (0x010A): the player's environmental hazards, each with its meter
  (NexusForever `ServerHazardList`, `Hazard`; `BezgelorWorld.Hazard`).

  A uint32 count, then per hazard: `hazard_id` 14 bits, `type` 3 bits (HazardType: 0 Breath,
  1 Radiation, 2 Temperature, 3 Proximity, 4 Timer), `meter` and `max` float32,
  `current_threshold` uint32, `proc_spell4_id` 18 bits, `hazard_unit_id` and `pulse_time_left`
  uint32, then the flags `unit_based`, `starts_full`, `enabled`, `suspended` and
  `do_not_refill`, one bit each.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct hazards: []

  @doc "A hazard of the list, with NexusForever's defaults."
  def hazard(fields) do
    Map.merge(
      %{
        hazard_id: 0,
        type: 0,
        meter: 0.0,
        max: 0.0,
        current_threshold: 0,
        proc_spell4_id: 0,
        hazard_unit_id: 0,
        pulse_time_left: 0,
        unit_based: false,
        starts_full: false,
        enabled: true,
        suspended: false,
        do_not_refill: false
      },
      Map.new(fields)
    )
  end

  @impl true
  def opcode, do: :server_hazard_list

  @impl true
  def write(%__MODULE__{hazards: hazards}, writer) do
    writer = PacketWriter.write_uint32_bits(writer, length(hazards))
    {:ok, Enum.reduce(hazards, writer, &write_hazard/2)}
  end

  defp write_hazard(h, writer) do
    writer
    |> PacketWriter.write_bits(h.hazard_id, 14)
    |> PacketWriter.write_bits(h.type, 3)
    |> PacketWriter.write_float32_bits(h.meter * 1.0)
    |> PacketWriter.write_float32_bits(h.max * 1.0)
    |> PacketWriter.write_uint32_bits(h.current_threshold)
    |> PacketWriter.write_bits(h.proc_spell4_id, 18)
    |> PacketWriter.write_uint32_bits(h.hazard_unit_id)
    |> PacketWriter.write_uint32_bits(h.pulse_time_left)
    |> bit(h.unit_based)
    |> bit(h.starts_full)
    |> bit(h.enabled)
    |> bit(h.suspended)
    |> bit(h.do_not_refill)
  end

  defp bit(writer, true), do: PacketWriter.write_bits(writer, 1, 1)
  defp bit(writer, _), do: PacketWriter.write_bits(writer, 0, 1)
end

defmodule BezgelorProtocol.Packets.World.ServerHazardAction do
  @moduledoc """
  ServerHazardAction (0x0109): what happens to one of the player's hazards (NexusForever
  `ServerHazardAction`): `hazard_id` 14 bits, `action` 3 bits (HazardAction: 0 Enable, 1 Remove,
  2 TriggerHazardsUpdatedEvent, 3 ClearAll).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct hazard_id: 0, action: 0

  @doc "HazardAction values."
  def enable, do: 0
  def remove, do: 1
  def updated, do: 2
  def clear_all, do: 3

  @impl true
  def opcode, do: :server_hazard_action

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.hazard_id, 14)
     |> PacketWriter.write_bits(p.action, 3)}
  end
end
