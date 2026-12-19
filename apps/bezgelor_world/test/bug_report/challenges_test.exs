defmodule BezgelorWorld.BugReport.ChallengesTest do
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.ScriptCase, only: [activity: 2, connection: 0, enter: 3, start_zone: 0]

  alias BezgelorWorld.BugReport.Challenges
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.Instance

  @gronyx 77
  @supply_run 47

  defp session({world, instance} = zone) do
    {_, %{id: id}} = account_with_character()
    guid = enter(zone, connection(), id: id)

    on_exit(fn ->
      BezgelorWorld.Social.Presence.offline(id)
      BezgelorWorld.SocialCase.settle()
    end)

    %{world_id: world, instance_id: instance, entity_guid: guid, character_id: id}
  end

  test "only known 14-bit challenge ids can be selected, even when no zone is available" do
    assert Challenges.valid_id?(@gronyx)

    for id <- [nil, "77", 77.0, -1, 0, 0x3FFF, 0x4000] do
      refute Challenges.valid_id?(id)
      assert Challenges.capture(%{}, id) == nil
    end

    absent = %{
      world_id: 950_000 + System.unique_integer([:positive]),
      entity_guid: 1,
      character_id: 1
    }

    for session <- [%{}, absent] do
      assert Challenges.choices(session) == []
      c = Challenges.capture(session, @gronyx)
      assert c == %{"id" => 77, "title" => "Grinding Up Gronyx", "active" => nil}
      assert Challenges.label(c) == "Grinding Up Gronyx (id 77)"
      assert Challenges.summary(c) == "State unavailable"
    end

    assert Challenges.label(%{"id" => 77, "title" => "Challenge 77"}) == "Challenge 77"
    assert Challenges.label(nil) == nil
  end

  test "the picker and report read just the reporting player's current run" do
    zone = start_zone()
    player = session(zone)
    other = session(zone)
    guid = player.entity_guid
    assert :ok = activity(zone, {:challenge, guid, :activate, @gronyx, 1})
    assert :ok = activity(zone, {:challenge, guid, :advance, @gronyx, 2})
    assert :ok = activity(zone, {:challenge, guid, :activate, @supply_run, 1})

    choices = Challenges.choices(player)
    assert Enum.sort(Enum.map(choices, & &1.id)) == [@supply_run, @gronyx]
    assert Enum.all?(choices, & &1.active)
    assert Challenges.choices(other) == []
    assert Challenges.choices(%{player | character_id: other.character_id}) == []
    assert %{"active" => false, "unlocked" => false} = Challenges.capture(other, @gronyx)

    c = Challenges.capture(player, @gronyx)
    assert %{"active" => true, "count" => 2, "goal" => 3, "tier" => 0} = c
    assert c["remaining_ms"] > 0
    assert Challenges.summary(c) =~ "Active, progress 2/3, tier 0"
  end

  test "a report records a weighted count as it is, not rounded down to CurrentCount" do
    zone = start_zone()
    player = session(zone)
    now = System.system_time(:millisecond)
    # Two steps with a fraction, as weighted kills make (`Challenge`, `step/4`).
    {s, _} = Challenge.activate(%Challenge{}, @gronyx, now, %{force: true})
    {s, _} = Challenge.progress(s, @gronyx, 0.4, now)
    {s, _} = Challenge.progress(s, @gronyx, 0.4, now)
    set_challenges(player, s, [786])

    c = Challenges.capture(player, @gronyx)
    assert %{"active" => true, "count" => 0.8, "goal" => 3} = c
    assert Challenges.summary(c) =~ "Active, progress 0.8/3, tier 0"
  end

  test "an expired run can still be selected without claiming its progress is current" do
    zone = start_zone()
    player = session(zone)
    now = System.system_time(:millisecond)
    start = now - Challenge.times().duration_ms
    {s, _} = Challenge.activate(%Challenge{}, @gronyx, start, %{force: true})
    {s, _} = Challenge.tick(s, now, %{})
    set_challenges(player, s, [786])

    assert [%{id: @gronyx, active: false}] = Challenges.choices(player)
    c = Challenges.capture(player, @gronyx)
    assert %{"active" => false, "unlocked" => true, "failure_count" => 1} = c
    refute Map.has_key?(c, "count")
    refute Map.has_key?(c, "remaining_ms")
    assert Challenges.summary(c) == "Inactive"
  end

  test "a full picker puts active, cooling down and local challenges ahead of other unlocks" do
    zone = start_zone()
    player = session(zone)
    now = System.system_time(:millisecond)
    local = Map.fetch!(Challenge.area_index(), 786)

    others =
      BezgelorData.list_challenges()
      |> Enum.map(& &1.id)
      |> Enum.reject(&(&1 in local or &1 in [@supply_run, 252]))
      |> Enum.take(20)

    s =
      Enum.reduce([@gronyx, 252 | others], %Challenge{}, fn id, s ->
        elem(Challenge.unlock(s, id, now), 0)
      end)

    s = put_in(s.records[252].cooldown_until, now + 60_000)
    {s, _} = Challenge.activate(s, @supply_run, now, %{force: true})
    set_challenges(player, s, [786])
    choices = Challenges.choices(player)
    assert length(choices) == 15
    assert [%{id: @supply_run, active: true}, %{id: 252}, %{id: @gronyx} | _] = choices
  end

  # Use the real zone lookup but advance game time without waiting for a timer or awarding loot.
  defp set_challenges(player, challenges, zones) do
    :sys.replace_state(Instance.via_tuple(player.world_id, player.instance_id), fn state ->
      update_in(state.player_challenges[player.entity_guid], fn entry ->
        %{entry | challenges: challenges, zones: zones}
      end)
    end)
  end
end
