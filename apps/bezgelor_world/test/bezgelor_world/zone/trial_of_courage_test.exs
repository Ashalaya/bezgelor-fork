defmodule BezgelorWorld.Zone.TrialOfCourageTest do
  @moduledoc """
  "Trial of Courage" (6339, Dominion, level 35, Wilderrun, Fort Vigilance): "Listen to Varonia Cazalon"
  (QuestObjective 9737, then 14639 after "Drink the right poison", 9738). Both listen steps are ActivateEntity
  (type 5, flags 3: sequential) over TargetGroup 8874, Varonia Cazalon 28198 alone, a hologram with no
  activate spell, prompt or gossip, so a live client sends nothing for her (player reports 934, 1836, 2397, 2414
  and 2478: she cannot be clicked and the step does not complete; every report's build predates the listed
  approach rule being on by default).

  The step is done by coming up to her (`ObjectiveRules.approach_unit?/1`, the listed steps above level 15;
  docs/design/designed-values.md, Quests). The poison step is an activation of one of the three potions
  (28199, 40316, 40317; each has an activate spell with an Activate effect). This drives the whole tail of the
  quest through the normal path: position updates and a cast activation.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @quest 6339
  @cazalon_id 28_198
  @bewilderment_id 28_199

  # designed_spawns.json (Varonia) and creature_spawns.json (the Potion of Bewilderment), world 22.
  @cazalon {1339.588, -724.96, -1943.985}
  @bewilderment {1326.817, -723.9854, -1938.523}
  # Where reports 2397 and 1836 were filed.
  @report_spot {1337.8, -724.8, -1943.0}
  # 15 m east of Varonia, the way in.
  @way_in {1355.0, -724.5, -1944.0}
  # Beside the Potion of Bewilderment, within its 3 m activation range.
  @at_potion {1328.3, -724.0, -1938.8}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The reported state: 6339 accepted, objective 9736 done, 9737, 9738 and 14639 at 0/1.
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: 22, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # A client's position updates, 0.875 m apart (125 ms at 7 m/s), from `from` to `to`.
  defp walk(zone, guid, {fx, fy, fz} = from, {tx, ty, tz} = to) do
    steps = max(1, ceil(distance(from, to) / 0.875))

    for i <- 1..steps do
      t = i / steps

      Instance.player_moved(
        zone,
        guid,
        {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)},
        nil
      )
    end

    _ = Instance.info(zone)
    :ok
  end

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp enter_player(zone, id),
    do:
      enter(zone, connection(),
        id: id,
        position: @way_in,
        character: [level: 33, faction_id: 166],
        health: 5_000
      )

  test "Varonia stands where the reports were filed, and the potions away from her" do
    assert distance(@cazalon, @report_spot) < 2.5
    assert distance(@cazalon, @way_in) > 10.0
    assert distance(@cazalon, @bewilderment) > 10.0
  end

  test "coming up to Varonia does the first listen step, and not from across the fort", %{
    id: id,
    zone: zone
  } do
    assert [_cazalon] = creatures_of(zone, @cazalon_id, @cazalon, 1.0)

    guid = enter_player(zone, id)
    collect_packets(200)

    # 9 m short of her: nothing yet.
    walk(zone, guid, @way_in, {1349.0, -724.5, -1944.0})
    assert objectives(id) == [1, 0, 0, 0]

    walk(zone, guid, {1349.0, -724.5, -1944.0}, @report_spot)
    assert objectives(id) == [1, 1, 0, 0], "coming up to Varonia Cazalon did not count"
  end

  test "listen, drink a poison, listen again: the quest's tail is done", %{id: id, zone: zone} do
    [cazalon] = creatures_of(zone, @cazalon_id, @cazalon, 1.0)
    [potion] = creatures_of(zone, @bewilderment_id, @bewilderment, 1.0)

    guid = enter_player(zone, id)
    collect_packets(200)

    walk(zone, guid, @way_in, @report_spot)
    assert objectives(id) == [1, 1, 0, 0]

    # Varonia stays for the player: the second listen step needs her.
    cazalon_guid = cazalon.entity.guid
    refute_receive {:connection_message, {:hide_creature, ^cazalon_guid}}, 300

    walk(zone, guid, @report_spot, @at_potion)
    Instance.activate_unit(zone, guid, potion.entity.guid, :cast, 301)

    assert eventually(fn -> objectives(id) == [1, 1, 1, 0] end, 5_000),
           "drinking the Potion of Bewilderment did not count: #{inspect(objectives(id))}"

    walk(zone, guid, @at_potion, @report_spot)
    assert objectives(id) == [1, 1, 1, 1], "coming back to Varonia Cazalon did not count"
  end
end
