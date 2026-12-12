defmodule BezgelorWorld.Zone.WeddingCaravanTest do
  @moduledoc """
  "Where Have All the Groomsmen Gone?" (5539), QuestObjective 8204 "Find the wedding party caravan":
  ActivateEntity over TargetGroup 7645, Lopp Groomsman 24218 alone, who stands on the step's marker
  (WorldLocation2 17755). 24218 has no activate spell, prompt or gossip, so arriving at the caravan did
  nothing (player reports 462 and 469). The step after it, "Find the groomsmen" (8307), is sequential,
  while the hidden talks 8239-8242 are not: players who talked to the four first were left with the
  hidden steps done and both visible steps at 0.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # designed_spawns.json, world 51 (Softsnow Meadows).
  @caravan {3793.674, -955.021, -719.848}
  # Where player report 469 was filed, at the caravan.
  @report_spot {3794.5, -955.1, -720.2}
  # 15 m short of the caravan, on the way from the groomsmen.
  @way_in {3781.0, -955.0, -712.0}
  @groomsmen [
    {24_119, {3760.559, -951.811, -698.089}},
    {24_120, {3752.267, -947.707, -686.677}},
    {24_121, {3738.851, -945.747, -691.036}},
    {24_122, {3738.851, -948.321, -705.143}}
  ]

  setup tags do
    # The step is for level 30 holders, above the band the approach rule was read for: an open question
    # for the owner, so it is off unless switched on. A zone reads the switch when it starts.
    if tags[:switch_on] do
      Application.put_env(:bezgelor_world, :designed_approach_steps, true)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :designed_approach_steps) end)
    end

    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The state four holders are in: the hidden talks done, 8204 and 8307 at 0.
    MemoryStore.save_quest(id, %{
      id: 5539,
      state: 1,
      flags: 2,
      objectives: [0, 0, 1, 1, 1, 1],
      reset: nil
    })

    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: @way_in, character: [level: 30], health: 5_000)

    collect_packets(200)
    {:ok, id: id, zone: zone, guid: guid}
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, 5539])

  # A client's position updates, 0.875 m apart (125 ms at 7 m/s), from `from` to `to`.
  defp walk(zone, guid, {fx, fy, fz}, {tx, ty, tz}) do
    steps = max(1, ceil(:math.sqrt((fx - tx) ** 2 + (fz - tz) ** 2) / 0.875))

    for i <- 1..steps do
      t = i / steps
      position = {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)}
      Instance.player_moved(zone, guid, position, nil)
    end

    _ = Instance.info(zone)
    :ok
  end

  defp talk_to_groomsmen(zone, guid) do
    for {creature_id, position} <- @groomsmen do
      [groomsman] = creatures_of(zone, creature_id, position, 2.0)
      walk(zone, guid, @way_in, position)
      Instance.entity_interact(zone, guid, groomsman.entity.guid)
      _ = Instance.info(zone)
      walk(zone, guid, position, @way_in)
    end
  end

  test "with nothing set, arriving at the caravan counts nothing", ctx do
    %{id: id, zone: zone, guid: guid} = ctx
    assert Application.get_env(:bezgelor_world, :designed_approach_steps, false) == false

    walk(zone, guid, @way_in, @report_spot)
    assert quest(id).objectives == [0, 0, 1, 1, 1, 1]
  end

  @tag :switch_on
  test "switched on, arriving at the caravan finds it, then the groomsmen can be found", ctx do
    %{id: id, zone: zone, guid: guid} = ctx
    [_] = creatures_of(zone, 24_218, @caravan, 2.0)

    walk(zone, guid, @way_in, @report_spot)
    assert quest(id).objectives == [1, 0, 1, 1, 1, 1], "arriving at the caravan gave no progress"

    walk(zone, guid, @report_spot, @way_in)
    talk_to_groomsmen(zone, guid)
    assert %{objectives: [1, 4, 1, 1, 1, 1], state: 2} = quest(id)
  end

  @tag :switch_on
  test "coming no nearer than 8 m finds nothing", %{id: id, zone: zone, guid: guid} do
    walk(zone, guid, @way_in, {3786.0, -955.0, -716.0})
    assert quest(id).objectives == [0, 0, 1, 1, 1, 1]
  end

  test "switched off, the step is as before", %{id: id} do
    Application.put_env(:bezgelor_world, :designed_approach_steps, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :designed_approach_steps) end)

    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: @way_in, character: [level: 30], health: 5_000)

    collect_packets(200)
    walk(zone, guid, @way_in, @report_spot)
    assert quest(id).objectives == [0, 0, 1, 1, 1, 1]
  end
end
