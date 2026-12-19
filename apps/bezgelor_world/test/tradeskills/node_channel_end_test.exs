defmodule BezgelorWorld.Tradeskills.NodeChannelEndTest do
  @moduledoc """
  A gathering tool's channel on a dug-in node ends when the node breaks: the node breaks with no
  death state (`Spell.Caster`, quiet_node_break) and is gathered and removed, so the channel's next
  pulse (finding its target broken or gone) sends the cast's
  ServerSpellFinish at once, rather than the client keeping the tool's animation running to the
  channel's end (10 s for a Novice pickaxe).
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Tradeskills
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  @position {3606.116, -844.536, -2145.469}
  @iron_node 18_563
  @pickaxe 12_631
  @pickaxe_spell 42_389

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    world_id = 990_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "NodeChannelEndTest"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    c = player("ChannelHand", level: 10).character
    {:ok, _} = Tradeskills.learn(%{id: c.id, name: c.name}, 13, 0)
    item = c.id |> BezgelorDb.Inventory.get_items(:bag) |> Enum.find(&(&1.item_id == @pickaxe))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid, character: c}
  end

  # The player (whose packets come to this test) in the zone, with a node of `health` in front of it.
  defp stand_at_node(ctx, health) do
    c = ctx.character
    guid = EntityId.player(c.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      c
      | race: 1, level: 10, total_xp: 0, faction_id: 167, active_path: 0, world_id: ctx.world_id, world_zone_id: 0, title: 0
    }

    :ok = Instance.enter(ctx.zone, entity, character, self())

    {x, y, z} = @position
    send(ctx.pid, {:harvest_respawn, %{entity_type: 5, creature_id: @iron_node, position: [x, y, z], display_info: 27_356}})
    [%{entity: %{guid: node}}] = Enum.filter(Instance.creatures_in_range(ctx.zone, @position, 5.0), &(&1.entity.creature_id == @iron_node))
    :ok = Instance.update_creature(ctx.zone, node, fn n -> %{n | entity: %{n.entity | health: health, max_health: health}} end)
    {guid, node}
  end

  test "a node broken by the first pulse ends the channel at the next, not at its end", ctx do
    {guid, node} = stand_at_node(ctx, 50)
    started = System.monotonic_time(:millisecond)
    Instance.cast_spell(ctx.zone, guid, %{spell4_id: @pickaxe_spell, target_id: node, client_cast_id: 1, user_initiated: false})

    # The first pulse (500 ms) breaks it; the second (1.5 s) finds it broken and finishes the cast.
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_finish, _}}, 4_000
    assert System.monotonic_time(:millisecond) - started < 4_000
  end
end
