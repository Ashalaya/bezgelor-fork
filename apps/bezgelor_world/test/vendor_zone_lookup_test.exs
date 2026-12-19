defmodule BezgelorWorld.VendorZoneLookupTest do
  @moduledoc """
  Opening a vendor looks the unit up in the player's own zone. Asking zone after zone made the player wait behind
  every busy zone's mailbox before theirs was reached.
  """
  # Not async: starts zone instances and traces what they receive.
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorProtocol.Packets.World.ClientEntityInteract
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.Zone.InstanceSupervisor

  @worlds Enum.to_list(910_150..910_155)

  setup do
    zones =
      Map.new(@worlds, fn world ->
        {:ok, pid} = InstanceSupervisor.start_instance(world, 1, %{id: world, name: "Test"})
        {world, pid}
      end)

    on_exit(fn -> for world <- @worlds, do: InstanceSupervisor.stop_instance(world, 1) end)
    {:ok, zones: zones}
  end

  # The player's zone: the one a search over the running instances reaches last.
  defp last_world do
    InstanceSupervisor.list_instances()
    |> Enum.map(&elem(&1, 0))
    |> Enum.filter(&(&1 in @worlds))
    |> List.last()
  end

  # The worlds whose zone was asked for a creature while `fun` ran.
  defp asked(zones, fun) do
    for {_world, pid} <- zones, do: :erlang.trace(pid, true, [:receive])
    fun.()

    for {world, pid} <- zones, reduce: [] do
      acc ->
        :erlang.trace(pid, false, [:receive])
        ref = :erlang.trace_delivered(pid)

        receive do
          {:trace_delivered, ^pid, ^ref} -> :ok
        end

        if lookups(pid) > 0, do: [world | acc], else: acc
    end
  end

  defp lookups(pid, n \\ 0) do
    receive do
      {:trace, ^pid, :receive, {:"$gen_call", _, {:get_unit, _}}} -> lookups(pid, n + 1)
      {:trace, ^pid, :receive, _} -> lookups(pid, n)
    after
      0 -> n
    end
  end

  defp open(world, unit_id) do
    packet = %ClientEntityInteract{type: ClientEntityInteract.vendor(), unit_id: unit_id}
    NpcHandler.handle_interact(self(), packet, %{world_id: world, instance_id: 1, entity_guid: 1})
  end

  test "only the player's zone is asked", %{zones: zones} do
    world = last_world()
    {:ok, unit} = CreatureManager.spawn_creature(1, {0.0, 0.0, 0.0}, world)

    assert asked(zones, fn -> open(world, unit) end) == [world]
  end

  test "a unit the player's zone does not have is still looked for in the others", %{zones: zones} do
    world = last_world()
    other = Enum.find(@worlds, &(&1 != world))
    {:ok, unit} = CreatureManager.spawn_creature(1, {0.0, 0.0, 0.0}, other)

    assert other in asked(zones, fn -> open(world, unit) end)
  end

  test "the lookup answers as the search over every zone did" do
    world = last_world()
    {:ok, unit} = CreatureManager.spawn_creature(1, {1.0, 2.0, 3.0}, world)

    for guid <- [unit, 987_654_321] do
      # (The unit as a handler reads it, `Creatures.unit_state/1`: #2551.)
      old = BezgelorWorld.Zone.Creatures.unit_state(CreatureManager.get_creature(guid))
      new = NpcHandler.vendor_unit(guid, {world, 1})
      assert (old && old.entity) == (new && new.entity)
    end

    assert NpcHandler.vendor_unit(unit, nil).entity.guid == unit
    assert NpcHandler.vendor_unit(unit, {999_999, 1}).entity.guid == unit
  end
end
