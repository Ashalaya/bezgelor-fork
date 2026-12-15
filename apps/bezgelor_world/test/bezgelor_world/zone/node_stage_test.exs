defmodule BezgelorWorld.Zone.NodeStageTest do
  @moduledoc """
  A dug-in mining node hit by a player (`Zone.Creatures.damage/5`): its stone steps down to the
  next smaller display at a third, two thirds and 80 % of its health lost, and the hit that breaks
  it tells the client no 0 health and no death (the model has no dug-in death: the client stood the
  crab up and let it fall over). An ordinary creature still shows its death.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Creatures

  # Algoroc; an Iron Node of NexusForever's captured object spawns (display 27356, 2310 health).
  @algoroc 22
  @iron_node 18_563
  @attacker 0x0100_0001

  setup do
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp loaded_node do
    {:ok, zone} = Store.get_creature_spawns(@algoroc)
    spawn_def = Enum.find(zone.object_spawns, &(&1.creature_id == @iron_node))
    {_count, cs} = Creatures.load_spawns(Creatures.new(@algoroc), spawns: [spawn_def])

    {guid, node} =
      Enum.find(cs.creatures, fn {_guid, c} -> c.entity.creature_id == @iron_node end)

    CreatureViewers.add(guid, self())
    {guid, node.entity.max_health, cs}
  end

  # Every packet sent to this viewer so far, as {opcode, payload}.
  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}} -> [{opcode, payload} | sent()]
    after
      0 -> []
    end
  end

  # The display of each ServerEntityVisualUpdate sent (UnitId u32, Race 5, Sex 2, CreatureId 18, DisplayInfo 17).
  defp displays(packets) do
    for {:server_entity_visual_update, payload} <- packets do
      reader = PacketReader.new(payload)
      {:ok, _unit, reader} = PacketReader.read_uint32(reader)
      {:ok, _race, reader} = PacketReader.read_bits(reader, 5)
      {:ok, _sex, reader} = PacketReader.read_bits(reader, 2)
      {:ok, _creature, reader} = PacketReader.read_bits(reader, 18)
      {:ok, display, _reader} = PacketReader.read_bits(reader, 17)
      display
    end
  end

  defp hit(cs, guid, amount) do
    {_result, cs} = Creatures.damage(cs, guid, @attacker, amount, now())
    cs
  end

  test "the stone steps down at a third, two thirds and 80 % of its health lost" do
    {guid, max, cs} = loaded_node()

    cs = hit(cs, guid, div(max, 3) - 10)
    assert displays(sent()) == []

    cs = hit(cs, guid, 20)
    assert displays(sent()) == [27_357]

    cs = hit(cs, guid, div(max, 3))
    assert displays(sent()) == [27_358]

    cs = hit(cs, guid, div(max * 8, 10) - (div(max, 3) - 10 + 20 + div(max, 3)) + 1)
    packets = sent()
    assert displays(packets) == [27_359]
    # The new model is held dug in again (Emotes 80).
    assert Enum.any?(packets, &match?({:server_entity_stand_state, _}, &1))

    # A player who comes later sees the smaller stone too.
    create = CreatureView.packets_for(Map.fetch!(cs.creatures, guid)) |> hd()
    assert {:server_entity_create, _} = create
    assert Map.fetch!(cs.creatures, guid).node_display == 27_359
  end

  test "the breaking hit sends no 0 health and no death state" do
    {guid, max, cs} = loaded_node()

    {result, _cs} = Creatures.damage(cs, guid, @attacker, max, now())
    assert {:ok, :killed, _} = result

    opcodes = Enum.map(sent(), &elem(&1, 0))
    refute :server_entity_death_state in opcodes
    refute :server_entity_health_update in opcodes
  end
end
