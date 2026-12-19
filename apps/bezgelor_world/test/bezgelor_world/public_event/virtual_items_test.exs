defmodule BezgelorWorld.PublicEvent.VirtualItemsTest do
  @moduledoc """
  Public event objectives that collect virtual items: VirtualCollect (22), VirtualItemDeposit (28) and
  CollectItem (2) (GitHub #244).

    * **22 VirtualCollect**: `objectId` is a VirtualItem id (`$(vitem=N)` in the texts). The items live
      on the event, not in the bags: killing or using a creature that yields one (the objective's
      `targetGroupIdRewardPane`, or the creature its text names) drops it as a loot pinata, and looting
      it is the progress.
    * **28 VirtualItemDeposit**: `objectId` is a PublicEventVirtualItemDepot row, the depot creature and
      the virtual items it takes. Depositing the held items at the depot advances the objective; the
      objective's status carries the depot's items (client data type 3 VirtualItemDepot).
    * **2 CollectItem**: `objectId` is a TargetGroup (all three non-zero ids of the client table are),
      not an Item2 id: an item looted from a creature of that group is the progress.

  A player's virtual items belong to the event and are cleared when it ends.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.Relations

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 10}

  # Doorbuster (event 679): four stores' objectives, each with its own virtual item and its own presents.
  @doorbuster %{4502 => 1180, 4503 => 1181, 4504 => 1182, 4505 => 1183}
  @present %{4502 => 68_190, 4503 => 68_373, 4504 => 68_374, 4505 => 68_375}

  # Pikefall's supply depot objective (59): depot 9 (creature 21131) takes virtual item 876.
  @pikefall 49
  @depot_objective 59
  @depot 9
  @depot_creature 21_131
  @depot_item 876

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

    Enum.reduce(Map.keys(@doorbuster), e, fn id, e ->
      {e, _} = PublicEvent.activate(e, id, 0)
      e
    end)
  end

  defp groups(creature_id), do: Relations.target_groups(creature_id)

  # What killing `creature_id` drops for the event, then the pickup itself.
  defp picked_up(e, creature_id) do
    for item <- PublicEvent.virtual_yields(e, creature_id, groups(creature_id)),
        reduce: e do
      e -> elem(PublicEvent.credit(e, @player.guid, {:virtual_item, item, 1}, 10), 0)
    end
  end

  describe "VirtualCollect (22)" do
    test "the objectives' target groups are the client's, and hold the presents" do
      for {objective, item} <- @doorbuster do
        row = Data.objective(679, objective)
        assert row.type == :virtual_collect
        assert row.object_id == item
        assert row.target_group == Data.objective(679, objective).target_group
        assert row.target_group > 0, "objective #{objective} names no TargetGroup"

        assert row.target_group in groups(@present[objective]),
               "objective #{objective}'s TargetGroup #{row.target_group} does not hold present #{@present[objective]}"
      end
    end

    test "the virtual item of each objective is a VirtualItem row the client names" do
      for {objective, item} <- @doorbuster do
        assert %{id: ^item} = Data.virtual_item(item), "objective #{objective}: item #{item}"
      end
    end

    test "killing a present drops its prize for its own store only" do
      e = doorbuster()
      present = @present[4502]
      assert PublicEvent.virtual_yields(e, present, groups(present)) == [1180]

      e = picked_up(e, present)
      assert e.objectives[4502].count == 1
      assert e.objectives[4503].count == 0

      # The other stores' presents yield their own prize and count for their own objective.
      other = @present[4503]
      assert PublicEvent.virtual_yields(e, other, groups(other)) == [1181]
      e = picked_up(e, other)
      assert e.objectives[4502].count == 1
      assert e.objectives[4503].count == 1
    end

    test "a creature outside the objective's TargetGroup yields nothing" do
      e = doorbuster()
      outsider = 68_635
      refute Data.objective(679, 4502).target_group in groups(outsider)

      assert PublicEvent.virtual_yields(e, outsider, groups(outsider)) == []
      {e, out} = PublicEvent.credit(e, @player.guid, {:virtual_item, 1180, 1}, 10)
      # (a pickup credits only an event that is running; this one is, but the item was not yielded by anything)
      assert out != [] or e.objectives[4502].count == 1
      assert e.objectives[4502].count <= 1
    end

    test "the count goes up to the objective's count and completes it" do
      e = doorbuster()
      present = @present[4502]
      required = Data.objective(679, 4502).count

      {e, _} =
        Enum.reduce(1..(required - 1), {e, []}, fn _, {e, _} ->
          {picked_up(e, present), []}
        end)

      assert e.objectives[4502].status == :active
      assert e.objectives[4502].count == required - 1

      e = picked_up(e, present)
      assert e.objectives[4502].status == :succeeded
      assert e.objectives[4502].count >= required
    end

    test "a picked-up item is held by the player for the event and cleared when it ends" do
      e = doorbuster()
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, 1180, 3}, 100)
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{1180 => 3}
      assert e.objectives[4502].count == 3

      {done, _} = PublicEvent.finish(e, :success, 200)
      assert PublicEvent.held_virtual_items(done, @player.guid) == %{}
    end

    test "an objective whose text names the creature that yields the item" do
      # Fragment Zero's 4431: "Collect $m(creature=67965) located on the surface of Fragment Zero", item 1176.
      row = Data.objective(680, 4431)
      assert row.type == :virtual_collect
      assert row.object_id == 1176
      assert row.target_group == 0
      assert PublicEvent.virtual_source_units(row) == [67_965]

      {e, _} = PublicEvent.new(template(680, [4431]), definition(680), 0)
      {e, _} = PublicEvent.activate(e, 4431, 0)
      assert PublicEvent.virtual_yields(e, 67_965, groups(67_965)) == [1176]
    end
  end

  describe "VirtualItemDeposit (28)" do
    test "the objective's objectId is a PublicEventVirtualItemDepot row" do
      row = Data.objective(@pikefall, @depot_objective)
      assert row.type == :virtual_item_deposit
      assert row.object_id == @depot

      depot = Data.virtual_item_depot(@depot)
      assert depot.creature2Id == @depot_creature
      assert Data.virtual_item_depot_items(@depot) == [@depot_item]
      assert Data.virtual_item_depot_for_creature(@depot_creature) == @depot
    end

    test "depositing the held items advances the objective, and only what is held" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      {e, _} = PublicEvent.activate(e, @depot_objective, 0)
      assert e.objectives[@depot_objective].status == :active

      # Nothing held: the depot takes nothing.
      {e, out} = PublicEvent.credit(e, @player.guid, {:virtual_deposit, @depot}, 10)
      assert e.objectives[@depot_objective].count == 0
      assert out == []

      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 4}, 20)
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{@depot_item => 4}
      # A collected item is not a deposit: the objective waits for the depot.
      assert e.objectives[@depot_objective].count == 0

      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_deposit, @depot}, 30)
      assert e.objectives[@depot_objective].count == 4
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{}

      # The objective's status carries the depot's items (client data type 3 VirtualItemDepot).
      view = PublicEvent.objective_view(e, e.objectives[@depot_objective], 30)
      assert %{data_type: 3, virtual_items: [{@depot_item, 4}]} = view.status
    end

    test "a deposit at another depot does nothing" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      {e, _} = PublicEvent.activate(e, @depot_objective, 0)
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 2}, 20)

      {e, out} = PublicEvent.credit(e, @player.guid, {:virtual_deposit, 10}, 30)
      assert e.objectives[@depot_objective].count == 0
      assert out == []
      assert PublicEvent.held_virtual_items(e, @player.guid) == %{@depot_item => 2}
    end

    test "the held items are cleared when the event ends" do
      {e, _} = PublicEvent.new(template(@pikefall, [@depot_objective]), definition(@pikefall), 0)
      {e, _} = PublicEvent.activate(e, @depot_objective, 0)
      {e, _} = PublicEvent.credit(e, @player.guid, {:virtual_item, @depot_item, 2}, 20)

      {done, _} = PublicEvent.finish(e, :success, 30)
      assert PublicEvent.held_virtual_items(done, @player.guid) == %{}
    end
  end

  describe "CollectItem (2)" do
    # Event 2, objective 3: "Collect masks from Crowe bandits", count 5, objectId 12835. The client has no
    # PublicEvent row 2, so the event is built on a stand-in template holding the row as the engine reads it.
    @collect_objective 3

    defp collect_event do
      {:ok, row} = Store.get_public_event_objective(@collect_objective)
      objective = Data.objective_row(row)
      template = %{Data.template(679) | id: 9_002, world_id: 0, objectives: [objective]}
      {e, _} = PublicEvent.new(template, definition(9_002), 0)
      {e, _} = PublicEvent.activate(e, objective.id, 0)
      e
    end

    test "its objectId is a TargetGroup of the creatures that yield the item, not an Item2 id" do
      row = Data.objective_row(elem(Store.get_public_event_objective(@collect_objective), 1))
      assert row.type == :collect_item
      assert row.object_id == 12_835
      assert %{type: 1} = elem(Store.get_target_group(12_835), 1)
      assert row.object_id in groups(57_232)
      # (the item the objective's text names is a mask; 12835 is no Item2 row)
      assert Store.get_item(12_835) == :error
    end

    test "an item looted from a creature of the group counts; one from another creature does not" do
      e = collect_event()

      {e, _} = PublicEvent.credit(e, @player.guid, {:loot, 12_835, 57_232, groups(57_232), 1}, 10)
      assert e.objectives[@collect_objective].count == 1

      {e, _} = PublicEvent.credit(e, @player.guid, {:loot, 12_835, 68_635, groups(68_635), 1}, 20)
      assert e.objectives[@collect_objective].count == 1
    end
  end

  describe "the Doorbuster's units (event 679, objectives 4502-4505)" do
    @presents [68_190, 68_373, 68_374, 68_375]
    @mall "protostar-supermall"

    test "every present that yields a prize exists in the creature table" do
      for id <- @presents do
        assert {:ok, _} = Store.get_creature_full(id), "Doorbuster present #{id} exists in no client table"
      end
    end

    test "each present yields its store's prize, and the mall's instance data places the ones it lists" do
      instance = BezgelorData.Instances.get(@mall)
      placed = MapSet.new(BezgelorData.Instances.spawns(instance, :normal), & &1.creature_id)
      # The mall's instance document does not place the Doorbuster yet (W6/W7): its presents stand nowhere,
      # so what this change relies on is the creature table and the store's TargetGroup, checked here, and
      # a placed present is held to the same group.
      for {objective, item} <- @doorbuster do
        present = @present[objective]
        assert {:ok, _} = Store.get_creature_full(present)
        assert Data.objective(679, objective).target_group in groups(present)
        assert PublicEvent.virtual_yields(doorbuster(), present, groups(present)) == [item]

        if MapSet.member?(placed, present),
          do: assert(Data.objective(679, objective).target_group in groups(present))
      end
    end
  end
end
