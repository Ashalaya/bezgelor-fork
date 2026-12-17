defmodule BezgelorWorld.Shiphand.InfestationHealTest do
  @moduledoc """
  Issue 2423: healing a contaminated shiphand of Infestation (world 1232, public event 95, the X-82's Medical Hallway).
  The report, a level 28 Engineer: "Healing abilities have no effect on the Contaminated Shiphands" (Creature2 23837,
  faction 843, level 19). PublicEventObjective 231, optional and for the medal, is the mission's healing objective:
  "Use medicine to heal $m(creature=23837)", four of them.

  A contaminated shiphand spawns wounded (a quarter of its health, designed: docs/design/designed-values.md, "Wounded
  quest units"), so a heal has something to restore, and the first player heal that lands on it counts it for the
  objective: four shiphands healed count four, and a second heal of one counts nothing more.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.{Infestation, InfestationMedicine, InfestationShip}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 240_000

  @event 95
  @shiphand 23_837
  # Esper - Mind Over Body, the tier-1 heal slotted at level 8: the test player's heal (Spell4Base 19030).
  @heal 19_030

  # 1438 "Find the Medical Bay" completes at its door (measured in the client); the Infestation of the 1.2.5 candidate
  # opens the supplies (230) and the healing (231) only from there.
  @proceed {0.03, -499.88, 26.0}
  @medbay_door {-34.41, -522.47, 87.21}

  defp zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, Infestation, nil},
          {:map, :all, InfestationShip, nil},
          {:public_event, [@event], Infestation.Event, nil},
          {:spell, [29_487], InfestationMedicine, nil}
        ]
      )

  # The contaminated shiphands of the Medical Hallway, standing (phase 3 of the event).
  defp shiphands(zone) do
    zone
    |> creatures_of(@shiphand, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead))
  end

  defp health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  # A level 28 player of a healing class, and the event at phase 3: the four shiphands stand in the hallway.
  defp reach_phase_three do
    zone = zone()

    player =
      enter_sturdy(zone, connection(),
        position: wl(49_654),
        id: 7_701,
        character: [class: 3, level: 28]
      )

    flush()
    assert eventually(fn -> event(zone, @event) end, 5_000)
    move(zone, player, @proceed)
    await_status(zone, @event, 228, :active)
    advance(zone, @event, 228, 3)
    await_status(zone, @event, 228, :succeeded)
    await_status(zone, @event, 1438, :active)
    move(zone, player, @medbay_door)
    await_status(zone, @event, 1438, :succeeded)
    await_status(zone, @event, 230, :active)
    advance(zone, @event, 230)
    await_status(zone, @event, 231, :active)

    assert eventually(fn -> length(shiphands(zone)) >= 4 end, 20_000),
           "the shiphands did not stand"

    flush()
    {zone, player}
  end

  # A real cast through the spell path, from beside the unit: its ServerSpellGo and the health it restores.
  defp heal!(zone, player, target, cast_id) do
    before = health(zone, target)
    move(zone, player, Instance.get_creature(zone, target).entity.position)
    Process.sleep(100)
    flush()

    :ok =
      Instance.cast_spell(zone, player, %{
        spell4_base_id: @heal,
        target_id: target,
        client_cast_id: cast_id
      })

    # The cast's Start, then its Go with the heal: the effect packet the client would show.
    await_packet(:server_spell_start, 5_000)
    await_packet(:server_spell_go, 20_000)

    assert eventually(fn -> health(zone, target) > before end, 20_000),
           "the heal did not reach the shiphand: #{before} health before and after"
  end

  test "a contaminated shiphand stands wounded, and a player's heal restores it" do
    {zone, player} = reach_phase_three()
    [shiphand | _] = shiphands(zone)
    max = shiphand.entity.max_health

    assert shiphand.entity.health < max,
           "the contaminated shiphand stands at full health (#{shiphand.entity.health}/#{max}): a heal has nothing to restore"

    assert shiphand.entity.faction == 843
    assert shiphand.ai.state != :dead
    heal!(zone, player, shiphand.entity.guid, 1)

    healed = Instance.get_creature(zone, shiphand.entity.guid)
    assert healed.entity.health <= max
    assert healed.ai.state != :dead, "the healed shiphand died"
    assert script_errors(zone) == []
  end

  test "each healed shiphand counts objective 231 once, and a second heal of one counts nothing" do
    {zone, player} = reach_phase_three()
    assert %{status: :active, count: 0} = objective(zone, @event, 231)
    assert length(shiphands(zone)) >= 4

    # (the event's Medical Hallway has five of them; the objective asks for four)
    shiphands(zone)
    |> Enum.take(4)
    |> Enum.map(& &1.entity.guid)
    |> Enum.with_index(1)
    |> Enum.each(fn {guid, cast_id} ->
      heal!(zone, player, guid, cast_id)

      assert eventually(fn -> objective(zone, @event, 231).count == cast_id end, 5_000),
             "healing a shiphand did not count: #{inspect(objective(zone, @event, 231))}"
    end)

    assert objective(zone, @event, 231).count == 4

    # The same shiphand wounded again and healed again: the heal lands, and the shiphand counts
    # nothing more, because it already counted for this player.
    [first | _] = shiphands(zone)
    guid = first.entity.guid
    max = first.entity.max_health
    Instance.update_creature(zone, guid, &put_in(&1.entity.health, max - 1_000))
    heal!(zone, player, guid, 5)
    assert health(zone, guid) > max - 1_000
    Process.sleep(500)
    assert objective(zone, @event, 231).count == 4, "a shiphand counted twice"
    assert script_errors(zone) == []
  end
end
