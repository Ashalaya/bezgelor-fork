defmodule BezgelorWorld.CreatureSnareRuntimeConfigTest do
  @moduledoc "CREATURE_SNARE turns the creature snare off when the server starts; unset, it stays on."
  use ExUnit.Case, async: false

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)

  setup do
    saved = System.get_env("CREATURE_SNARE")
    on_exit(fn -> if saved, do: System.put_env("CREATURE_SNARE", saved), else: System.delete_env("CREATURE_SNARE") end)
    System.delete_env("CREATURE_SNARE")
  end

  defp setting, do: @runtime |> Config.Reader.read!(env: :dev, target: :host) |> get_in([:bezgelor_world, :creature_snare])

  test "unset leaves it alone; on and off set it; anything else stops the start" do
    assert setting() == nil
    System.put_env("CREATURE_SNARE", "off")
    assert setting() == false
    System.put_env("CREATURE_SNARE", "on")
    assert setting() == true
    System.put_env("CREATURE_SNARE", "maybe")
    assert_raise RuntimeError, ~r/CREATURE_SNARE is not on or off/, &setting/0
  end
end
