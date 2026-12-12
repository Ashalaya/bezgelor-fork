defmodule BezgelorWorld.CreatureIndexRuntimeConfigTest do
  @moduledoc """
  CREATURE_INDEX and CREATURE_INDEX_CHECK_EVERY are settings of the running server. config.exs is
  read when a release is built, so they must be read in config/runtime.exs as well, or setting them
  on the server does nothing.
  """
  use ExUnit.Case, async: false

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)
  @names ~w(CREATURE_INDEX CREATURE_INDEX_CHECK_EVERY)

  setup do
    saved = for k <- @names, do: {k, System.get_env(k)}

    on_exit(fn ->
      for {k, v} <- saved, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    Enum.each(@names, &System.delete_env/1)
  end

  defp index_config do
    @runtime
    |> Config.Reader.read!(env: :dev, target: :host)
    |> get_in([:bezgelor_world, :creature_index])
  end

  test "unset, the runtime config leaves the built settings alone" do
    assert index_config() == nil
  end

  test "each variable sets only its own setting when the server starts" do
    System.put_env("CREATURE_INDEX_CHECK_EVERY", "100")
    assert index_config() == [check_every: 100]

    System.put_env("CREATURE_INDEX", "on")
    assert Enum.sort(index_config()) == [check_every: 100, use: true]

    System.put_env("CREATURE_INDEX", "off")
    System.delete_env("CREATURE_INDEX_CHECK_EVERY")
    assert index_config() == [use: false]
  end

  test "a value that is not understood stops the start" do
    System.put_env("CREATURE_INDEX", "yes please")
    assert_raise RuntimeError, ~r/CREATURE_INDEX is not on or off/, &index_config/0

    System.delete_env("CREATURE_INDEX")
    System.put_env("CREATURE_INDEX_CHECK_EVERY", "often")
    assert_raise RuntimeError, ~r/CREATURE_INDEX_CHECK_EVERY is not a whole number/, &index_config/0
  end
end
