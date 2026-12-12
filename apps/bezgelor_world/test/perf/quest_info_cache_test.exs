defmodule BezgelorWorld.Perf.QuestInfoCacheTest do
  # async: false: call counting is global to the node, and one case changes a switch.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.Info

  defp quest_ids,
    do: Store.list(:quests) |> Enum.map(&(Map.get(&1, :id) || Map.get(&1, :ID))) |> Enum.sort()

  # What the boot task does. (`apply`: so that the test also runs where there is no cache.)
  defp warm, do: if(function_exported?(Info, :warm, 0), do: apply(Info, :warm, []), else: :ok)
  defp reset, do: if(function_exported?(Info, :reset, 0), do: apply(Info, :reset, []), else: :ok)

  setup do
    Code.ensure_loaded!(Info)
    warm()
    :ok
  end

  test "every quest's info is the one built from the tables" do
    ids = quest_ids()
    assert length(ids) > 5_000
    kept = Enum.map(ids, &Info.get/1)

    reset()
    built = Enum.map(ids, &Info.get/1)
    warm()

    assert Enum.zip(ids, Enum.zip(kept, built)) |> Enum.reject(fn {_, {a, b}} -> a == b end) == []
    assert Info.get(999_999_999) == :error
    assert Info.get(0) == :error
  end

  test "the event direction switch still changes the places of the quests it governs" do
    on = Map.new(quest_ids(), &{&1, Info.get(&1)})
    Application.put_env(:bezgelor_world, :event_direction_places, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :event_direction_places) end)

    changed = for {id, info} <- on, Info.get(id) != info, do: id
    assert changed != []

    Application.delete_env(:bezgelor_world, :event_direction_places)
    assert Enum.all?(changed, &(Info.get(&1) == on[&1]))
  end

  test "getting a quest's info reads no table once the infos are built" do
    ids = Enum.take_every(quest_ids(), 50)
    mfa = {Store, :get_quest, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])
    Enum.each(ids, &Info.get/1)
    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    assert calls == 0
  end
end
