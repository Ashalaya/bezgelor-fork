defmodule BezgelorData.ZoneMapRuntimeConfigTest do
  @moduledoc "ZONE_MAP_RETRY_MS is read in config/runtime.exs when the server starts."
  use ExUnit.Case, async: false

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)
  @name "ZONE_MAP_RETRY_MS"

  setup do
    saved = System.get_env(@name)
    on_exit(fn -> if saved, do: System.put_env(@name, saved), else: System.delete_env(@name) end)
    System.delete_env(@name)
  end

  defp retry do
    @runtime
    |> Config.Reader.read!(env: :dev, target: :host)
    |> get_in([:bezgelor_data, :zone_map_retry_ms])
  end

  test "unset, the runtime config leaves the default (30 s) alone" do
    assert retry() == nil
  end

  test "a whole number of milliseconds is read" do
    System.put_env(@name, "5000")
    assert retry() == 5000
  end

  test "a value that is not a whole number stops the start" do
    System.put_env(@name, "soon")
    assert_raise RuntimeError, ~r/ZONE_MAP_RETRY_MS is not a whole number/, &retry/0
  end
end
