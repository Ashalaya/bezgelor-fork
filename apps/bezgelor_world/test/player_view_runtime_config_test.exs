defmodule BezgelorWorld.PlayerViewRuntimeConfigTest do
  @moduledoc """
  PLAYER_VIEW_RANGE and PLAYER_FORGET_RANGE are settings of the running server, read in config/runtime.exs when it
  starts (config.exs is read when a release is built).
  """
  use ExUnit.Case, async: false

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)
  @names ["PLAYER_VIEW_RANGE", "PLAYER_FORGET_RANGE"]

  setup do
    saved = for name <- @names, do: {name, System.get_env(name)}

    on_exit(fn ->
      for {name, value} <- saved, do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)

    Enum.each(@names, &System.delete_env/1)
  end

  defp config do
    @runtime
    |> Config.Reader.read!(env: :dev, target: :host)
    |> get_in([:bezgelor_world, :player_view])
  end

  test "unset, the runtime config leaves config.exs's range (200 m) alone" do
    assert config() == nil
  end

  test "the view range and the forget range are read in metres" do
    System.put_env("PLAYER_VIEW_RANGE", "200")
    assert config() == [range: 200.0]

    System.put_env("PLAYER_FORGET_RANGE", "250.5")
    assert Enum.sort(config()) == [forget: 250.5, range: 200.0]
  end

  test "a release is built with the range on at 200 m (config.exs)" do
    built =
      Path.expand("../../../config/config.exs", __DIR__)
      |> Config.Reader.read!(env: :prod, target: :host)
      |> get_in([:bezgelor_world, :player_view])

    assert built == [range: 200.0]
  end

  test "a value that is not a number of metres stops the start" do
    System.put_env("PLAYER_VIEW_RANGE", "far")
    assert_raise RuntimeError, ~r/PLAYER_VIEW_RANGE is not a number of metres/, &config/0
  end
end
