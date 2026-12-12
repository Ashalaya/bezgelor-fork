defmodule BezgelorWorld.Quest.MountHandInTest do
  @moduledoc """
  Reports 1758, 1919, 1931: the mount quests 10611 (Exile) and 10613 (Dominion) have two hand-in
  places in Quest2 (the receiver location and an alternate one, beside the last step's course), and
  the receiver stood only at the first: a player who finished the course found nobody at the other
  (WorldLocation2 53249 and 53263).
  """
  use BezgelorWorld.ScriptCase, async: false

  # {quest, receiver shown for it, world, alternate receiver location, primary receiver location}
  @hand_ins [
    {10_611, 75_901, 51, 53_249, 53_256},
    {10_613, 75_902, 22, 53_263, 53_264}
  ]

  for {quest, receiver, world, alternate, primary} <- @hand_ins do
    test "quest #{quest}: its receiver stands at both hand-in places" do
      {:ok, row} = BezgelorData.Store.get(:quests, unquote(quest))
      assert row[:worldLocation2IdAltReceiver00] == unquote(alternate)

      zone =
        start_zone(
          world_id: unquote(world),
          instance_id: 847_000 + System.unique_integer([:positive])
        )

      for location <- [unquote(alternate), unquote(primary)] do
        {:ok, l} = BezgelorData.Store.get_world_location(location)
        at = {l.position0, l.position1, l.position2}
        assert [_] = creatures_of(zone, unquote(receiver), at, 5.0), "location #{location}"
      end
    end
  end
end
