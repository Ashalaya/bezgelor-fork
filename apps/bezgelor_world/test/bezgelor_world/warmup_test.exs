defmodule BezgelorWorld.WarmupTest do
  @moduledoc """
  The lookup tables that a zone's first enter, quest accept or class pet cast used to build in
  its own process are built at start-up (`BezgelorWorld.Warmup`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.{Challenge, CreatureManager, Faction, ScriptCase, Warmup}

  alias BezgelorWorld.Quest.{
    Abilities,
    Info,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    Relations,
    ScanSteps,
    StarterItems,
    StepForms,
    TagAuras
  }

  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.{Instance, Pets}

  @moduletag timeout: 300_000

  # The modules whose tables Warmup builds (their `:persistent_term` keys start with the module).
  @modules [
    Pets,
    Abilities,
    ObjectiveRules,
    BezgelorWorld.Quest.ChecklistIndex,
    BezgelorWorld.Quest.DesignedCalls,
    ScanSteps,
    TagAuras,
    StarterItems,
    StepForms,
    Challenge,
    Faction,
    BezgelorWorld.Zone.CreatureCombat
  ]

  # Tables of modules whose others are built elsewhere at start-up, or are none of the warm-up's.
  @keys [
    {Relations, :faction_groups},
    {Relations, :faction_group_creatures},
    {AuraEffects, :activate_spells}
  ]

  # Static data read from JSON files at the first use (the loot tables are 10 MB of JSON: 0.3 s in the
  # zone that rolled the first drop).
  @data_modules [
    BezgelorData.Loot,
    BezgelorData.CreatureAbilities,
    BezgelorData.AmbientEmotes,
    BezgelorData.CreatureVisualEffects,
    BezgelorData.CreatureRespawns,
    BezgelorData.UnitFlags,
    BezgelorData.UnitNameGroups
  ]

  defp reset_tables do
    for {key, _} <- :persistent_term.get(), owned?(key), do: :persistent_term.erase(key)
  end

  defp owned?(key) when key in @keys, do: true

  defp owned?(key),
    do: is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) in (@modules ++ @data_modules)

  # The tables read whole (`BezgelorData.Store.list/1`) while `fun` runs in this process.
  defp scans(fun) do
    parent = self()

    collector =
      spawn_link(fn ->
        receive do
          :stop -> send(parent, {:scans, collect([])})
        end
      end)

    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    try do
      fun.()
    after
      :erlang.trace(self(), false, [:call])
    end

    send(collector, :stop)
    assert_receive {:scans, tables}, 5_000
    tables
  end

  defp collect(acc) do
    receive do
      {:trace, _pid, :call, {BezgelorData.Store, :list, [table]}} -> collect([table | acc])
    after
      200 -> acc
    end
  end

  # What a zone does with them on the first enter, quest accept, use of a quest unit, creature swing and pet cast.
  defp first_uses do
    Abilities.wanted(QuestLog.new())
    Faction.kill_target?(1)
    Faction.protected_defender?(%{creature_id: 1, faction: 0})
    Faction.protected_escort?(%{creature_id: 1, faction: 0})
    ObjectiveRules.inert_steps()
    ObjectiveRules.touch_collectables()
    ObjectiveRules.event_success_objectives()
    ScanSteps.unit?(1)
    TagAuras.for_activation(1, QuestLog.new())
    Challenge.creature_groups(1)
    Challenge.area_index()
    Pets.pet_attack(33_353)
    Pets.swing_phase(33_353, 1)
    StarterItems.items(1)
    StepForms.wanted(QuestLog.new())
    Relations.faction_group_creatures(3513)
    AuraEffects.activate_spell?(1)
  end

  setup do
    reset_tables()
    on_exit(&reset_tables/0)
  end

  test "without it, those first uses read the client tables whole" do
    assert scans(&first_uses/0) != []
  end

  test "after run/0 the first uses read no table" do
    timings = Warmup.run()
    assert Enum.map(timings, &elem(&1, 0)) == Enum.map(Warmup.steps(), &elem(&1, 0))

    assert scans(&first_uses/0) == []
  end

  # The first use of a quest unit after a start: the zone read the 53,000 creatures whole for each of these, and
  # answered nobody for over a second (a Power Regulator, RegulatorFreezeTest).
  test "after run/0 the first use of a unit reads no table" do
    for first_use <- [
          fn -> ScanSteps.unit?(24_999) end,
          fn -> TagAuras.for_activation(24_999, QuestLog.new()) end
        ] do
      assert :creatures_full in scans(first_use)
    end

    reset_tables()
    Warmup.run()

    assert scans(fn -> ScanSteps.unit?(24_999) end) == []
    assert scans(fn -> TagAuras.for_activation(24_999, QuestLog.new()) end) == []
  end

  # Quest 6296 of the Everstar Grove and the creature that gives it.
  @quest 6296
  @giver 27_755

  # The first quest accepted after a restart held zone 990 for 1,228 ms, after the warm-up had ended:
  # the accept built the starter items and the faction groups from the creature table.
  test "after the start-up tables and run/0 the first quest accept in a zone reads no table" do
    {zone, pid, guid} = zone_with_player()
    boot_tables()
    reset_tables()
    assert :creatures_full in zone_scans(zone, pid, fn -> accept(zone, guid) end)

    {zone, pid, guid} = zone_with_player()
    reset_tables()
    Warmup.run()
    assert zone_scans(zone, pid, fn -> accept(zone, guid) end) == []
  end

  # What `BezgelorWorld.Application` builds before `Warmup.run/0`.
  defp boot_tables do
    Relations.warm()
    ObjectiveRules.pass_through_units()
    Info.warm()
  end

  defp zone_with_player do
    id = 7_000_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = ScriptCase.start_zone()
    {:ok, giver} = CreatureManager.spawn_creature(1, {1.0, 0.0, 0.0}, elem(zone, 0))
    :ok = Instance.update_creature(zone, giver, &put_in(&1.entity.creature_id, @giver))
    guid = ScriptCase.enter(zone, ScriptCase.connection(), id: id, character: [race: 4])
    {zone, GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), {guid, id}}
  end

  defp accept(zone, {guid, id}) do
    Instance.quest_accept(zone, guid, @quest)
    _ = Instance.info(zone)
    assert %{state: 1} = MemoryStore.dump(id).quests[@quest]
  end

  # As `scans/1`, for the zone process.
  defp zone_scans(zone, pid, fun) do
    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
    1 = :erlang.trace(pid, true, [:call])
    fun.()
    _ = Instance.info(zone)
    1 = :erlang.trace(pid, false, [:call])
    ref = :erlang.trace_delivered(pid)
    assert_receive {:trace_delivered, ^pid, ^ref}, 5_000
    zone_tables([])
  end

  defp zone_tables(acc) do
    receive do
      {:trace, _pid, :call, {BezgelorData.Store, :list, [table]}} -> zone_tables([table | acc])
    after
      0 -> acc
    end
  end

  test "after run/0 the loot tables and the creature data files are loaded" do
    for module <- @data_modules do
      refute loaded?(module), "#{inspect(module)} is loaded before run/0"
    end

    Warmup.run()

    for module <- @data_modules do
      assert loaded?(module), "#{inspect(module)} is not loaded by run/0"
    end
  end

  defp loaded?(module) do
    Enum.any?(:persistent_term.get(), fn {key, _} ->
      is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) == module
    end)
  end

  test "a second run reads nothing: what the first built is kept" do
    Warmup.run()
    assert scans(&Warmup.run/0) == []
  end
end
