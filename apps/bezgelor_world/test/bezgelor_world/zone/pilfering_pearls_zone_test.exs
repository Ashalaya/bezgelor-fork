defmodule BezgelorWorld.Zone.PilferingPearlsZoneTest do
  @moduledoc """
  Pilfering Pearls (challenge 328) in a real Levian Bay zone instance. On vm1 (2026-11-30) the
  owner started it from the challenge log and the clams showed the use, but nothing was
  visible and the server log said nothing, whether a use counted or not. A use of a Seaspine
  Mollusk (26462, a challenge object whose activate spell is 1817) counts for the player who
  started the challenge, the client is sent the update, and the log says what happened to every
  use that a challenge of the player's takes (or that reached no unit at all).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  import ExUnit.CaptureLog

  alias BezgelorWorld.Zone.Instance

  @pearls 328
  @mollusk 26_462
  # The first Seaspine Mollusk spawn (creature_spawns.json, Levian Bay object_spawns) and a spot beside it.
  @clam {-3526.688, -1000.929, -5898.674}
  @beside {-3525.0, -1000.9, -5897.0}

  # The tests run at the warning level; these lines are info.
  setup do
    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)
    :ok
  end

  defp enter_levian_bay do
    zone = start_zone(world_id: 1387, instance_id: 810_000 + System.unique_integer([:positive]))
    player = enter(zone, connection(), position: @beside, character: [level: 10], health: 10_000)
    collect_packets(200)
    {zone, player}
  end

  defp use_mollusk(zone, player) do
    assert [%{entity: %{guid: unit}} | _] = creatures_of(zone, @mollusk, @clam, 2.0)
    Instance.activate_unit(zone, player, unit)
  end

  defp count(zone, player) do
    case activity(zone, {:player_challenges, player}).challenges.active[@pearls] do
      %{count: n} -> n
      _ -> nil
    end
  end

  @tag skip: @needs_client_data
  test "using a mollusk after starting Pilfering Pearls counts, tells the client and is logged" do
    {zone, player} = enter_levian_bay()
    assert :ok = activity(zone, {:challenge, player, :unlock, @pearls, 1})
    assert :ok = activity(zone, {:challenge, player, :activate, @pearls, 1})
    collect_packets(300)

    log =
      capture_log(fn ->
        use_mollusk(zone, player)
        assert eventually(fn -> count(zone, player) == 1 end, 5_000)
        # The update reaches the client with the cast's packets.
        ops = for {op, _} <- collect_packets(1_000), do: op
        assert :server_challenge_update in ops
      end)

    assert log =~
             ~r/\[Challenge\] Character \d+ used creature #{@mollusk}: counted for \[#{@pearls}\]/
  end

  @tag skip: @needs_client_data
  test "a mollusk used before the challenge was started starts it, and the use counts" do
    {zone, player} = enter_levian_bay()
    assert :ok = activity(zone, {:challenge, player, :unlock, @pearls, 1})

    log =
      capture_log(fn ->
        use_mollusk(zone, player)
        # The use is a cast; its end is what the challenge sees.
        Process.sleep(4_000)
      end)

    assert log =~
             ~r/\[Challenge\] Character \d+ used creature #{@mollusk}: counted for \[#{@pearls}\]/

    assert activity(zone, {:player_challenges, player}).challenges.active[@pearls].count == 1
  end

  @tag skip: @needs_client_data
  test "with challenge_event_starts off, a mollusk used before the start is logged as unlocked but not started" do
    Application.put_env(:bezgelor_world, :challenge_event_starts, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_event_starts) end)

    {zone, player} = enter_levian_bay()
    assert :ok = activity(zone, {:challenge, player, :unlock, @pearls, 1})

    log =
      capture_log(fn ->
        use_mollusk(zone, player)
        # The use is a cast; its end is what the challenge sees.
        Process.sleep(4_000)
      end)

    assert log =~
             ~r/\[Challenge\] Character \d+ used creature #{@mollusk}: not counted, \[#{@pearls}\] unlocked but not started/

    assert activity(zone, {:player_challenges, player}).challenges.active == %{}
  end

  test "a press of a unit that is not in the zone is logged" do
    {zone, player} = enter_levian_bay()

    log =
      capture_log(fn ->
        Instance.activate_unit(zone, player, 4_000_000_000)
        Process.sleep(500)
      end)

    assert log =~ "pressed unit 4000000000 (cast), which is not in zone 1387: ignored"
  end
end
