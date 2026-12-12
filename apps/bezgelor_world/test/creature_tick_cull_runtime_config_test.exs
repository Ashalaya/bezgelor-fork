defmodule BezgelorWorld.CreatureTickCullRuntimeConfigTest do
  @moduledoc """
  CREATURE_TICK_CULL is a setting of the running server. config.exs is read when a release is built, so it must be
  read in config/runtime.exs as well, or setting it on the server does nothing.
  """
  use ExUnit.Case, async: false

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)
  @name "CREATURE_TICK_CULL"

  setup do
    saved = System.get_env(@name)

    on_exit(fn ->
      if saved, do: System.put_env(@name, saved), else: System.delete_env(@name)
    end)

    System.delete_env(@name)
  end

  defp cull_config do
    @runtime
    |> Config.Reader.read!(env: :dev, target: :host)
    |> get_in([:bezgelor_world, :creature_tick_cull])
  end

  test "unset, the runtime config leaves the built setting alone (off)" do
    assert cull_config() == nil
  end

  test "on and off set the setting when the server starts" do
    System.put_env(@name, "on")
    assert cull_config() == true

    System.put_env(@name, "off")
    assert cull_config() == false
  end

  test "a value that is not understood stops the start" do
    System.put_env(@name, "maybe")
    assert_raise RuntimeError, ~r/CREATURE_TICK_CULL is not on or off/, &cull_config/0
  end
end
