defmodule BezgelorDb.TestPlans.QuorumTest do
  use ExUnit.Case, async: true

  alias BezgelorDb.TestPlans.Quorum

  # Results in the order they were reported.
  defp r(account_id, verdict, opts \\ []),
    do: %{account_id: account_id, verdict: verdict, owner: Keyword.get(opts, :owner, false)}

  describe "needed/1" do
    test "P1 to P3 need two testers, P4 one" do
      assert Enum.map(1..4, &Quorum.needed/1) == [2, 2, 2, 1]
    end
  end

  describe "state/2 for P1 to P3" do
    test "nothing reported is open" do
      assert Quorum.state(1, []) == :open
    end

    test "one pass waits for a second tester" do
      assert Quorum.state(2, [r(1, "pass")]) == {:waiting, 1, 2}
    end

    test "two different testers who agree settle the case" do
      assert Quorum.state(1, [r(1, "pass"), r(2, "pass")]) == {:done, "pass"}
      assert Quorum.state(3, [r(1, "fail"), r(2, "fail")]) == {:done, "fail"}
    end

    test "two different testers who disagree escalate to the owner" do
      assert Quorum.state(1, [r(1, "pass"), r(2, "fail")]) == :escalated
      assert Quorum.state(2, [r(1, "fail"), r(2, "pass")]) == :escalated
    end

    test "the same tester twice counts once" do
      assert Quorum.state(1, [r(1, "pass"), r(1, "pass")]) == {:waiting, 1, 2}
    end

    test "a tester who changes their verdict counts with the latest one only" do
      assert Quorum.state(1, [r(1, "pass"), r(1, "fail")]) == {:waiting, 1, 2}
      assert Quorum.state(1, [r(1, "pass"), r(1, "fail"), r(2, "fail")]) == {:done, "fail"}
    end

    test "a comment is not a verdict" do
      assert Quorum.state(1, [r(1, "comment")]) == :open
      assert Quorum.state(1, [r(1, "pass"), r(2, "comment")]) == {:waiting, 1, 2}
    end

    test "a later disagreement escalates a settled case" do
      assert Quorum.state(2, [r(1, "pass"), r(2, "pass"), r(3, "fail")]) == :escalated
    end
  end

  describe "state/2 for P4" do
    test "one result settles it" do
      assert Quorum.state(4, [r(1, "pass")]) == {:done, "pass"}
      assert Quorum.state(4, [r(1, "fail")]) == {:done, "fail"}
    end
  end

  describe "the owner" do
    test "the owner's own result counts alone" do
      assert Quorum.state(1, [r(9, "pass", owner: true)]) == {:decided, "pass"}
    end

    test "the owner's result settles an escalated case" do
      results = [r(1, "pass"), r(2, "fail"), r(9, "fail", owner: true)]
      assert Quorum.state(1, results) == {:decided, "fail"}
    end

    test "the owner's latest verdict wins; the owner's comment is not one" do
      assert Quorum.state(2, [r(9, "fail", owner: true), r(9, "pass", owner: true)]) ==
               {:decided, "pass"}

      assert Quorum.state(2, [r(9, "comment", owner: true)]) == :open
    end
  end

  describe "visible?/3: what a tester's list shows" do
    test "an open case is shown to everyone" do
      assert Quorum.visible?(1, [], 1)
    end

    test "a case a tester reported is hidden from that tester and shown to the others until settled" do
      results = [r(1, "pass")]
      refute Quorum.visible?(1, results, 1)
      assert Quorum.visible?(1, results, 2)
    end

    test "a settled case is hidden from every tester" do
      refute Quorum.visible?(1, [r(1, "pass"), r(2, "pass")], 3)
      refute Quorum.visible?(4, [r(1, "pass")], 2)
    end

    test "an escalated case is hidden from testers and shown to the owner" do
      results = [r(1, "pass"), r(2, "fail")]
      refute Quorum.visible?(1, results, 3)
      assert Quorum.visible?(1, results, 9, owner: true)
    end

    test "a case the owner decided is hidden from the owner too" do
      refute Quorum.visible?(1, [r(9, "pass", owner: true)], 9, owner: true)
    end

    test "a comment does not hide the case from its writer" do
      assert Quorum.visible?(1, [r(1, "comment")], 1)
    end
  end
end
