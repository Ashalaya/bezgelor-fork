defmodule BezgelorWorld.PublicEvent.VirtualItemsTest do
  @moduledoc """
  Public event objectives that collect virtual items: VirtualCollect (22), VirtualItemDeposit (28) and
  CollectItem (2) (GitHub #244).

    * **22 VirtualCollect**: `objectId` is a VirtualItem id (the texts print it as `$(vitem=N)`). The
      items live on the event, not in the bags: a unit of the objective's `targetGroupIdRewardPane`, or
      the unit its text names (`$m(creature=N)`), drops the item as a loot pinata
      (LootItemType VirtualItem) and looting it is the progress.
    * **28 VirtualItemDeposit**: `objectId` is a PublicEventVirtualItemDepot row: the depot creature and
      the virtual items it takes. Collecting an item the depot takes puts it in the player's hands for
      the event; using the depot is the deposit, and the items deposited are the progress.
    * **2 CollectItem**: `objectId` is a TargetGroup in all three non-zero rows of the client table, not
      an Item2 id: an item looted from a creature of that group is the progress.

  A player's virtual items belong to the event and are cleared when it ends.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.Relations

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 10}

  # Doorbuster (event 679): four stores' objectives, each with its own virtual item, TargetGroup and
  # present (the last creature of the group; the two before it are the store door).
  @doorbuster %{4502 => {1180, 68_190}, 4503 => {1181, 68_373}, 4504 => {1182, 68_374}, 4505 => {1183, 68_375}}

  # Fragment Zero (event 680), objective 4431: "Collect $m(creature=67965) ...", virtual item 1176.
  @fragment_zero 680
  @fragment_objective 4431
  @cargo_crate 67_965
  @fragment_item 1176

  # Sunstorm Village (event 399), objective 1726: the Spiny Fragment Depot 47943 takes item 838.
  @sunstorm 399
  @sunstorm_objective 1726
  @sunstorm_depot 2
  @sunstorm_depot_creature 47_943
  @sunstorm_item 838

  # Pikefall (event 49), objective 59: depot 9 (creature 21131) takes virtual item 876.
  @pikefall 49
  @depot_objective 59
  @depot 9
  @depot_creature 21_131
  @depot_item 876

  # Star-Comm Depot (event 572), objective 2544: the text names both the unit the codes come from
  # (Corrupted Vault Scout 58394) and the depot they go in (Star-Comm Depot 58396).
  @star_comm 572
  @star_comm_objective 2544
  @star_comm_source 58_394
  @star_comm_depot 58_396
  @star_comm_item 1031

  # CollectItem (event 2), objective 3: "Collect masks from Crowe bandits", count 5, objectId 12835.
  @collect_event 9002
  @collect_objective 3
  @collect_group 12_835
  @collect_creature 57_232

  setup_all do
    Relations.warm()
    :ok
  end

  defp definition(id, extra \\ %{}),
    do: Definitions.parse(%{"events" => [Map.merge(%{"id" => id}, extra)]}) |> Map.fetch!(id)

  # The event's template with only the objectives `ids`.
  defp template(id, ids) do
    t = Data.template(id)
    %{t | objectives: Enum.filter(t.objectives, &(&1.id in ids))}
  end

  defp doorbuster(extra \\ %{}) do
    {e, _} = PublicEvent.new(template(679, Map.keys(@doorbuster)), definition(679, extra), 0)
    Enum.reduce(Map.keys(@doorbuster), e, fn id, e -> activate(e, id) end)
  end

  defp activate(event, id) do
    {e, _} = PublicEvent.activate(event, id, 0)
    e
  end

  defp groups(creature_id), do: Relations.target_groups(creature_id)

  # What killing `creature_id` drops for the event, then the pickup itself.
  defp picked_up(e, creature_id) do
    for item <- PublicEvent.virtual_yields(e, creature_id, groups(creature_id)), reduce: e do
      e -> elem(PublicEvent.credit(e, @player.guid, {:virtual_item, item, 1}, 10), 0)
    end
  end

  defp count(e, objective), do: e.objectives[objective].count

  describe "VirtualCollect (22)" do
    test "each objective's objectId is a VirtualItem row, and its TargetGroup holds its present" do
      for {objective, {item, present}} <- @doorbuster do
        row = Data.objective(679, objective)
        assert row.type == :virtual_collect
        assert row.object_id == item
        assert %{id: ^item} = Data.virtual_item(item), "objective #{objective}: no VirtualItem #{item}"
        assert row.target_group > 0, "objective #{objective} names no TargetGroup"
        assert row.target_group in groups(present)
      end
    end

    test "the text names the unit where the target group names none" do
      row = Data.objective(@fragment_zero, @fragment_objective)
      assert row.type == :virtual_collect
      assert row.object_id == @fragment_item
      assert row.target_group == 0
      assert PublicEvent.virtual_source_units(row) == [@cargo_crate]
    end

    test "killing a present drops its own store's prize, and only that store's" do
      e = doorbuster()
      {item, present} = Map.fetch!(@doorbuster, 4502)
      assert PublicEvent.virtual_yields(e, present, groups(present)) == [item]

      e = picked_up(e, present)
      assert count(e, 4502) == 1
      assert count(e, 4503) == 0

      {other_item, other} = Map.fetch!(@doorbuster, 4503)
      assert PublicEvent.virtual_yields(e, other, groups(other)) == [other_item]
      e = picked_up(e, other)
      assert count(e, 4502) == 1
      assert count(e, 4503) == 1
    end

    test "a creature outside the objective's TargetGroup yields nothing" do
      e = doorbuster()
      outsider = 68_635
      refute Data.objective(679, 4502).target_group in groups(outsider)
      assert PublicEvent.virtual_yields(e, outsider, groups(outsider)) == []
    end

    test "a pickup credits only the objective whose virtual item it is" do
      e = doorbuster()
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, 1181, 1}, 10)
      assert count(e, 4503) == 1
      assert count(e, 4502) == 0
      assert count(e, 4504) == 0
      assert count(e, 4505) == 0
    end

    test "the count goes up to the objective's count and completes it" do
      e = doorbuster()
      {_item, present} = Map.fetch!(@doorbuster, 4502)
      required = Data.objective(679, 4502).count

      e =
        Enum.reduce(1..(required - 1), e, fn _, e -> picked_up(e, present) end)

      assert e.objectives[4502].status == :active
      assert count(e, 4502) == required - 1

      e = picked_up(e, present)
      assert e.objectives[4502].status == :succeeded
      assert count(e, 4502) >= required
    end

    test "the held items are the player's for the event, and are cleared when it ends" do
      e = doorbuster()
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, 1180, 3}, 100)
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{1180 => 3}
      assert count(e, 4502) == 3
      assert PublicEvent.held_virtual_items(e, @player.guid + 1) == %{}

      {done, _} = PublicEvent.finish(e, :success, 200)
      assert PublicEvent.held_virtual_items(done, @player.guid) == %{}
      assert done.virtual_items == %{}
    end

    test "the text-named unit yields the item when the objective is running" do
      {e, _} = PublicEvent.new(template(@fragment_zero, [@fragment_objective]), definition(@fragment_zero), 0)
      # Not active yet: nothing yields.
      assert PublicEvent.virtual_yields(e, @cargo_crate, groups(@cargo_crate)) == []

      e = activate(e, @fragment_objective)
      assert PublicEvent.virtual_yields(e, @cargo_crate, groups(@cargo_crate)) == [@fragment_item]

      e = picked_up(e, @cargo_crate)
      assert count(e, @fragment_objective) == 1
    end
  end

  describe "VirtualItemDeposit (28)" do
    test "the objective's objectId is a PublicEventVirtualItemDepot row" do
      row = Data.objective(@sunstorm, @sunstorm_objective)
      assert row.type == :virtual_item_deposit
      assert row.object_id == @sunstorm_depot

      depot = Data.virtual_item_depot(@sunstorm_depot)
      assert depot.creature2Id == @sunstorm_depot_creature
      assert Data.virtual_item_depot_items(@sunstorm_depot) == [@sunstorm_item]
      assert Data.virtual_item_depot_for_creature(@sunstorm_depot_creature) == @sunstorm_depot
      assert Data.virtual_item_depot_for_creature(1) == nil
    end

    test "every type 28 row's objectId is a depot row, and every depot takes an item" do
      for row <- Store.list(:public_event_objectives), row.publicEventObjectiveTypeEnum == 28, row.objectId > 0 do
        assert %{id: id} = Data.virtual_item_depot(row.objectId), "objective #{row.ID}: depot #{row.objectId}"
        assert id == row.objectId
        refute Data.virtual_item_depot_items(row.objectId) == [], "depot #{id} takes no item"
      end
    end

    test "collecting fills the player's hands; depositing moves them to the objective" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      e = activate(e, @depot_objective)
      assert e.objectives[@depot_objective].status == :active

      # Nothing held: the depot takes nothing.
      {e, out} = PublicEvent.credit(e, @player.guid, {:virtual_deposit, @depot}, 10)
      assert count(e, @depot_objective) == 0
      assert out == []

      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 4}, 20)
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{@depot_item => 4}
      # A collected item is not a deposit: the objective waits for the depot.
      assert count(e, @depot_objective) == 0

      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_deposit, @depot}, 30)
      assert count(e, @depot_objective) == 4
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{}
    end

    test "a deposit at another depot does nothing and keeps what is held" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      e = activate(e, @depot_objective)
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 2}, 20)

      {e, out} = PublicEvent.credit(e, @player.guid, {:virtual_deposit, @sunstorm_depot}, 30)
      assert count(e, @depot_objective) == 0
      assert out == []
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{@depot_item => 2}
    end

    test "the depot's items and the player's holdings go to the player as status data" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      e = activate(e, @depot_objective)
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 3}, 20)

      {_e, out} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 1}, 30)

      {_guid, %{objective_id: @depot_objective, status: status}} =
        Enum.find(out, fn
          {:send, _guid, %{objective_id: @depot_objective}} -> true
          _ -> false
        end)

      assert %{data_type: 3, virtual_items: [{@depot_item, 4}], count: 0} = status
    end

    test "the held items are cleared when the event ends" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      e = activate(e, @depot_objective)
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 2}, 20)

      {done, _} = PublicEvent.finish(e, :success, 30)
      assert PublicEvent.held_virtual_items(done, @player.guid) == %{}
    end

    test "the unit the text names yields the depot's item, the depot itself does not" do
      row = Data.objective(@star_comm, @star_comm_objective)
      assert row.object_id == 10
      assert PublicEvent.virtual_source_units(row) == [@star_comm_source]

      {e, _} = PublicEvent.new(template(@star_comm, [@star_comm_objective]), definition(@star_comm), 0)
      e = activate(e, @star_comm_objective)

      assert PublicEvent.virtual_yields(e, @star_comm_source, groups(@star_comm_source)) == [@star_comm_item]
      assert PublicEvent.virtual_yields(e, @star_comm_depot, groups(@star_comm_depot)) == []
    end
  end

  describe "CollectItem (2)" do
    # The client has no PublicEvent row 2, so the row is built into a stand-in template.
    defp collect_event do
      {:ok, row} = Store.get(:public_event_objectives, @collect_objective)
      objective = Data.objective_row(row)
      template = %{Data.template(679) | id: @collect_event, world_id: 0, objectives: [objective]}
      e = elem(PublicEvent.new(template, definition(@collect_event), 0), 0)
      activate(e, objective.id)
    end

    test "its objectId is a TargetGroup of the creatures that yield the item, not an Item2 id" do
      {:ok, row} = Store.get(:public_event_objectives, @collect_objective)
      objective = Data.objective_row(row)
      assert objective.type == :collect_item
      assert objective.object_id == @collect_group
      assert %{type: 1} = elem(Store.get_target_group(@collect_group), 1)
      assert objective.object_id in groups(@collect_creature)
      assert Store.get(:items, @collect_group) == :error
    end

    test "an item looted from a creature of the group counts; one from another creature does not" do
      e = collect_event()

      {e, _} = PublicEvent.credit(e, @player.guid, {:loot, 71_000, @collect_creature, groups(@collect_creature), 1}, 10)
      assert count(e, @collect_objective) == 1

      {e, _} = PublicEvent.credit(e, @player.guid, {:loot, 71_000, 68_635, groups(68_635), 1}, 20)
      assert count(e, @collect_objective) == 1
    end
  end

  describe "the units these objectives rely on" do
    # The units whose instance data is not on this base: the Doorbuster's stores (the mall instance
    # document, W6/W7) and the units of events whose instances are not built here (108, 332, 444, 597,
    # 572: no definition loads them). A unit placed nowhere that is not listed here fails the test.
    @pending_instance_data MapSet.new(
                            [
                              # Doorbuster (679), the four stores' doors and presents
                              68_187,
                              68_250,
                              68_190,
                              68_328,
                              68_329,
                              68_373,
                              68_330,
                              68_331,
                              68_374,
                              68_332,
                              68_333,
                              68_375,
                              # Containment Facility R-12 (108), the Primal Core Control Room (444), the Crow's
                              # library (597)
                              10_833,
                              10_834,
                              38_809,
                              48_130,
                              48_131,
                              48_132,
                              48_133,
                              63_340,
                              65_222,
                              # the Star-Comm Depot's "inoperable" scouts (572, world 2979)
                              58_394
                            ]
                          )

    test "every unit a VirtualCollect or VirtualItemDeposit objective relies on is placed" do
      relied =
        for row <- Store.list(:public_event_objectives),
            row.publicEventObjectiveTypeEnum in [22, 28],
            objective = Data.objective_row(row),
            id <- PublicEvent.relied_units(objective),
            uniq: true,
            do: id

      unplaced = Enum.reject(relied, &placed_unit?/1)

      assert unplaced -- MapSet.to_list(@pending_instance_data) == [],
             "units no spawn or instance data places: #{inspect(unplaced -- MapSet.to_list(@pending_instance_data))}"

      # Not vacuous: the crate of Fragment Zero and the two depots this change counts stand somewhere.
      assert Enum.all?([@cargo_crate, @sunstorm_depot_creature, @star_comm_depot], &placed_unit?/1)
    end
  end

  # Every creature id a spawn or instance document places (the server's spawn tables).
  defp placed_unit?(creature_id) do
    creatures =
      for zone <- Store.get_all_spawn_zones(),
          spawn <- zone.creature_spawns,
          do: spawn.creature_id

    instance =
      for doc <- BezgelorData.Instances.all(),
          spawn <- BezgelorData.Instances.spawns(doc, :normal),
          do: spawn.creature_id

    creature_id in creatures or creature_id in instance
  end
end
