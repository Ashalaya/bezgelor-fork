defmodule BezgelorWorld.Perf.ServiceNpcTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Faction

  # The Creature2 columns, as they were named on every call.
  defp quests(creature, prefix) do
    for i <- 0..24,
        key = String.to_atom(prefix <> String.pad_leading(Integer.to_string(i), 2, "0")),
        Map.get(creature, key) not in [0, nil],
        do: Map.get(creature, key)
  end

  # The answer as it was worked out before: the creature's row, then its vendor.
  defp from_the_row(creature, id) do
    quests(creature, "questIdGiven") != [] or quests(creature, "questIdReceive") != [] or
      match?({:ok, _}, Store.get_vendor_by_creature(id))
  end

  defp creature_ids,
    do: Store.list(:creatures_full) |> Enum.map(&(Map.get(&1, :ID) || Map.get(&1, :id)))

  test "every creature, and every vendor, is a service NPC exactly as before" do
    vendors = Store.list(:npc_vendors) |> Enum.map(& &1.creature_id)

    ids =
      Enum.uniq(creature_ids() ++ Enum.filter(vendors, &(is_integer(&1) and &1 > 0))) ++
        [999_999_999]

    assert length(ids) > 50_000

    different =
      Enum.reject(ids, fn id ->
        creature =
          case Store.get_creature_full(id) do
            {:ok, c} -> c
            :error -> %{}
          end

        Faction.service_npc?(%{creature_id: id}) == from_the_row(creature, id)
      end)

    assert different == []
  end

  test "the quest lists of every creature are the ones its columns name" do
    for creature <- Store.list(:creatures_full) do
      id = Map.get(creature, :ID) || Map.get(creature, :id)
      assert Store.get_quests_for_creature_giver(id) == quests(creature, "questIdGiven")
      assert Store.get_quests_for_creature_receiver(id) == quests(creature, "questIdReceive")
    end
  end

  test "the check copies no creature row" do
    ids = Enum.take(creature_ids(), 500)
    Enum.each(ids, &Faction.service_npc?(%{creature_id: &1}))

    mfa = {Store, :get_creature_full, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])
    Enum.each(ids, &Faction.service_npc?(%{creature_id: &1}))
    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    assert calls == 0
  end
end
