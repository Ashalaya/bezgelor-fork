defmodule BezgelorWorld.Quest.GeneticProbeZoneTest do
  @moduledoc """
  Field Study (Dominion 7753 objective 14398, Exile 8075 objective 14588) in Wilderrun: the player uses the
  captured Genetic Analysis Probe (Creature2 39208) at Twilight Grove and the step is done. Player reports
  670, 1996 and 2018 stood beside it with the step at 0/1; this replays them through a real zone instance
  (world 22 and its captured spawns), from where they stood, by the activation cast the client sends.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 60_000

  @world 22
  @probe 39_208
  @probe_at {2176.716, -776.2426, -4439.752}

  # {report, quest, where the player stood, faction}
  @reports [
    {1996, 8075, {2176.4, -776.7, -4436.5}, 167},
    {2018, 7753, {2178.5, -776.6, -4440.8}, 166}
  ]

  setup do
    zone = start_zone(world_id: @world, instance_id: 860_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  for {report, quest, at, faction} <- @reports do
    test "report #{report}: activating the probe finishes quest #{quest}'s step", %{zone: zone} do
      quest = unquote(quest)
      id = 64_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})

      guid =
        enter(zone, connection(),
          id: id,
          position: unquote(Macro.escape(at)),
          character: [faction_id: unquote(faction), class: 1, level: 38],
          health: 100_000
        )

      assert [%{entity: %{guid: probe}}] = creatures_of(zone, @probe, @probe_at, 5.0)

      Instance.activate_unit(zone, guid, probe, :cast, 7)

      assert eventually(
               fn ->
                 match?(
                   %{state: 2, objectives: [1]},
                   MemoryStore.dump(id) |> get_in([:quests, quest])
                 )
               end,
               5_000
             ),
             "quest #{quest}: #{inspect(MemoryStore.dump(id) |> get_in([:quests, quest]))}"
    end
  end
end
