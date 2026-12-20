defmodule BezgelorWorld.WarmupStepsTest do
  @moduledoc """
  The tables the first use of a unit reads are steps of `BezgelorWorld.Warmup`. `BezgelorWorld.WarmupTest` proves
  what the steps build, but needs the client tables; this holds the list where they are absent, so a step that
  is dropped is noticed there too.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Quest.{ScanSteps, TagAuras}
  alias BezgelorWorld.Warmup

  test "the first Holo-Crypt wake finds the bind points built at start-up" do
    assert {:bind_points, &BezgelorWorld.BindPoint.all/0} in Warmup.steps()
  end

  test "the first use of a unit finds its tables built at start-up" do
    assert {:scan_steps, &ScanSteps.all/0} in Warmup.steps()
    assert {:tag_auras, &TagAuras.givers/0} in Warmup.steps()
  end
end
