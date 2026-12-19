defmodule BezgelorWorld.Group.ZoneHooksTest do
  # Uses the application's Group.Manager (membership comes from its ETS table). Group.Manager.request/2
  # asks Moderation.shadowed?, which looks the account up in the database when Presence has none.
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Group.{Manager, ZoneHooks}

  @a 9_100_001
  @b 9_100_002
  @c 9_100_003

  defp online(cid, name) do
    Manager.player_online(cid, %{
      name: name,
      faction: 167,
      race: 1,
      class: 1,
      sex: 0,
      level: 3,
      path: 0,
      guid: EntityId.player(cid),
      connection: self(),
      world_id: 426,
      world_zone_id: 647,
      instance_id: 1,
      position: {0.0, 0.0, 0.0},
      health: 600,
      health_max: 600
    })
  end

  setup do
    online(@a, "HookA")
    online(@b, "HookB")
    online(@c, "HookC")
    Manager.request(:invite, [@a, "HookB", System.monotonic_time(:millisecond)])
    Manager.sync()
    Manager.request(:invite_response, [@b, Manager.group_id(@a), true])
    Manager.sync()

    on_exit(fn ->
      for cid <- [@a, @b, @c], do: Manager.player_offline(cid)
      Manager.request(:leave, [@a, Manager.group_id(@a) || 0, true])
      Manager.sync()
    end)

    :ok
  end

  defp zone(players, instance \\ nil) do
    %{
      zone_data: if(instance, do: %{instance: instance}, else: %{}),
      player_info:
        Map.new(players, fn {cid, _pos, _hp, ghost} ->
          {EntityId.player(cid), %{character: %{id: cid}, ghost: ghost}}
        end),
      entities:
        Map.new(players, fn {cid, pos, hp, _ghost} ->
          {EntityId.player(cid),
           %Entity{guid: EntityId.player(cid), type: :player, position: pos, health: hp}}
        end)
    }
  end

  test "group members near the kill share it; strangers, the dead and the far away don't" do
    a = EntityId.player(@a)
    b = EntityId.player(@b)
    creature = %Entity{position: {0.0, 0.0, 0.0}}
    assert Manager.members(@a) == [@a, @b]

    near =
      zone([
        {@a, {1.0, 0.0, 0.0}, 600, nil},
        {@b, {50.0, 0.0, 0.0}, 600, nil},
        {@c, {2.0, 0.0, 0.0}, 600, nil}
      ])

    assert Enum.sort(ZoneHooks.credited(near, [a], creature)) == Enum.sort([a, b])

    far = zone([{@a, {1.0, 0.0, 0.0}, 600, nil}, {@b, {150.0, 0.0, 0.0}, 600, nil}])
    assert ZoneHooks.credited(far, [a], creature) == [a]

    dead = zone([{@a, {1.0, 0.0, 0.0}, 600, nil}, {@b, {5.0, 0.0, 0.0}, 0, %{guid: 1}}])
    assert ZoneHooks.credited(dead, [a], creature) == [a]
  end

  test "in an instance the whole party there takes a kill's quest credit; its experience keeps the near, living rule" do
    a = EntityId.player(@a)
    b = EntityId.player(@b)
    creature = %Entity{position: {0.0, 0.0, 0.0}}
    run = %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}

    # (@b across the arena; @c near, but no groupmate)
    players = [
      {@a, {1.0, 0.0, 0.0}, 600, nil},
      {@b, {140.0, 0.0, 0.0}, 600, nil},
      {@c, {2.0, 0.0, 0.0}, 600, nil}
    ]

    assert Enum.sort(ZoneHooks.quest_credited(zone(players, run), [a], creature)) ==
             Enum.sort([a, b])

    assert ZoneHooks.credited(zone(players, run), [a], creature) == [a]

    # (a member that died at the pull is still on the run)
    dead = [{@a, {1.0, 0.0, 0.0}, 600, nil}, {@b, {5.0, 0.0, 0.0}, 0, %{guid: 1}}]

    assert Enum.sort(ZoneHooks.quest_credited(zone(dead, run), [a], creature)) ==
             Enum.sort([a, b])

    assert ZoneHooks.credited(zone(dead, run), [a], creature) == [a]

    # The open world keeps one rule for both: alive and within 100 units.
    assert ZoneHooks.quest_credited(zone(players), [a], creature) == [a]
    assert ZoneHooks.quest_credited(zone(dead), [a], creature) == [a]
  end
end
