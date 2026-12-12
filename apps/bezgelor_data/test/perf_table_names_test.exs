defmodule BezgelorData.PerfTableNamesTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.Store

  defp prefixed(prefix) do
    for name <- :ets.all(),
        is_atom(name),
        text = Atom.to_string(name),
        String.starts_with?(text, prefix),
        do: name
  end

  test "every table is read by its name" do
    tables = prefixed("bezgelor_data_")
    assert length(tables) > 100

    for name <- tables do
      "bezgelor_data_" <> table = Atom.to_string(name)
      assert Store.count(String.to_existing_atom(table)) == :ets.info(name, :size)
    end
  end

  test "reading a row or an index builds no atom from a string" do
    mfa = {:erlang, :binary_to_atom, 2}
    {:ok, faction} = Store.get_faction2(171)
    :erlang.trace_pattern(mfa, true, [:call_count])

    for _ <- 1..1_000 do
      {:ok, ^faction} = Store.get_faction2(171)
      Store.get_faction2_children(faction.id)
      Store.count(:factions2)
    end

    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    # Other processes of the node may build an atom meanwhile; the reads above made thousands.
    assert calls < 100
  end
end
