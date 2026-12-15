defmodule BezgelorWorld.Zone.ExoLab14DefenceTest do
  @moduledoc """
  Last One In, Shut the Door (4853): after Exo-Lab Door Control Console 1 (18341) the defence 6751 is two waves at
  the console, an Augmented XAS Scientist and two Eldan Probes, then an Eldan Augmentor; the step is done when the
  second wave is dead (`Scripts.ExoLab14Defence`; a client test and a retail recording).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.ExoLab14Defence

  @quest 4853

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # The map scripts of world 51 as production binds them (`Script.Registry`).
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 810_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp quest(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp alive(zone, ids, site),
    do: for(id <- ids, c <- creatures_of(zone, id, site, 40.0), c.entity.health > 0, do: c)

  test "the first console's defence: two waves, then the step is done", %{id: id, zone: zone} do
    %{site: site, waves: waves} = ExoLab14Defence.consoles()[18_341]
    quest(id, [1, 1, 0, 0, 0])

    guid =
      enter(zone, connection(),
        id: id,
        position: site,
        character: [level: 14],
        health: 5_000_000
      )

    first = Enum.uniq(waves.first)
    assert eventually(fn -> length(alive(zone, first, site)) == 3 end, 6_000), "no first wave"
    assert alive(zone, waves.second, site) == []

    for c <- alive(zone, first, site), do: damage(zone, c.entity.guid, guid, 10_000_000)

    assert eventually(fn -> length(alive(zone, waves.second, site)) == 1 end, 15_000),
           "no second wave after the first died"

    for c <- alive(zone, waves.second, site), do: damage(zone, c.entity.guid, guid, 10_000_000)

    assert eventually(
             fn ->
               match?(
                 %{objectives: [1, 1, 1, 0, 0]},
                 Enum.find(MemoryStore.load(id), &(&1.id == @quest))
               )
             end,
             5_000
           ),
           "the defence step was not done"
  end

  test "each console's small Caretaker hologram has a green copy at its place, shown once its defence is won" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(51)
    gate = &BezgelorWorld.Zone.VisibilityGates.gate/1

    # {red, green, red's gate, green's gate}: objective 2 or 4 of Last One In not done / done.
    for {red, green, red_gate, green_gate} <- [
          {23_582, 23_584, 7836, 7838},
          {23_583, 23_585, 7837, 7839}
        ] do
      assert [red_at] = for(d <- defs, d.creature_id == red, do: d)
      assert [green_at] = for(d <- defs, d.creature_id == green, do: d)

      assert red_at.position
             |> Enum.zip(green_at.position)
             |> Enum.all?(fn {a, b} -> abs(a - b) < 0.01 end)

      assert gate.(red) == red_gate
      assert gate.(green) == green_gate
    end
  end
end
