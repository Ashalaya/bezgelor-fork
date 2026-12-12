defmodule BezgelorWorld.Spell.FeedbackGlanceTest do
  @moduledoc """
  The Engineer's Feedback becomes usable after a glanced attack (reports 823, 1744).

  Client data: Feedback's tooltip (text 369389) ends "Usable after Glancing an attack", and
  the Engineer's "On Start" passive 58450 has the Proc for it (effect 178862: trigger 249,
  casting "Feedback - Proc Fluff" 70459, a 5 s aura, while Feedback 26059 is on the action
  set, prerequisite 29815). Other trigger-249 rows read the same way in their tooltips
  (Plasma Wall, text 311216, "Glancing an attack deals ... damage to the attacker"; Atomic
  Spear, text 231502, "Usable after Glancing an attack"). The server fired no trigger 249.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @on_start 58_450
  @fluff 70_459
  @feedback 26_059
  @ricochet 41_429
  # UnitProperty2 164, the base chance that an attack on the unit glances.
  @base_glance_chance 164

  setup do
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, false) end)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp info(zone, player), do: zone_state(zone).player_info[player]

  defp aura_spells(zone, player),
    do: info(zone, player) |> Map.get(:auras, %{}) |> Map.values() |> Enum.map(& &1.spell4_id)

  # An Engineer whose every attack taken glances, with `action_set`, in a fight.
  defp fight(%{zone: {world_id, instance} = zone}, action_set) do
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 2, level: 20)
    eventually(fn -> @on_start in aura_spells(zone, player) end)

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[player], fn info ->
        %{
          info
          | spells: Map.put(info.spells, :action_set, action_set),
            properties: Map.put(info.properties, @base_glance_chance, 1.0)
        }
      end)
    end)

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 100_000, level: 20)
    cast(zone, player, {:spell4, @ricochet}, mob, 1)
    {player, mob}
  end

  test "a glanced attack lights Feedback", %{zone: zone} = ctx do
    {player, _mob} = fight(ctx, [@feedback])
    eventually(fn -> @fluff in aura_spells(zone, player) end, 15_000, "no Feedback Fluff")
  end

  test "without Feedback on the action set nothing is lit", %{zone: zone} = ctx do
    {player, _mob} = fight(ctx, [])
    Process.sleep(8_000)
    refute @fluff in aura_spells(zone, player)
  end
end
