defmodule BezgelorData.PageChecksTest do
  use ExUnit.Case, async: true

  alias BezgelorData.PageChecks

  test "the page comparison runs on main, batch branches and tags" do
    assert PageChecks.run?(%{"CIRCLE_BRANCH" => "main"})
    assert PageChecks.run?(%{"CIRCLE_BRANCH" => "batch/2026-12-21"})
    assert PageChecks.run?(%{"CIRCLE_TAG" => "v1.2.8"})
    assert PageChecks.run?(%{"CIRCLE_BRANCH" => "fix/anything", "CIRCLE_TAG" => "v1.2.8"})
    assert PageChecks.skip_reason(%{"CIRCLE_BRANCH" => "main"}) == false
  end

  test "it is skipped on a pull request branch and on a person's own machine, with a reason" do
    branches = ["fix/quest", "pull/2957", "mainline"]

    for env <- [%{} | Enum.map(branches, &%{"CIRCLE_BRANCH" => &1})] do
      refute PageChecks.run?(env)
      assert PageChecks.skip_reason(env) =~ "BEZGELOR_CHECK_PAGES=1"
    end
  end

  test "BEZGELOR_CHECK_PAGES decides first" do
    assert PageChecks.run?(%{"BEZGELOR_CHECK_PAGES" => "1"})
    assert PageChecks.run?(%{"BEZGELOR_CHECK_PAGES" => "1", "CIRCLE_BRANCH" => "fix/quest"})
    refute PageChecks.run?(%{"BEZGELOR_CHECK_PAGES" => "0", "CIRCLE_BRANCH" => "main"})
  end
end
