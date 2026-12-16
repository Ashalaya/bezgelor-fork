defmodule BezgelorWorld.Zone.SlowMessagesTest do
  @moduledoc """
  A zone names the message it took too long over (`Zone.SlowMessages`): on production (1.1.5, 2026-12-08) zone
  51/1 stopped handling messages for 0.25 to 2 s at a time while its ticks stayed short, and nothing said which
  message it was busy with.
  """
  # Not async: the threshold is read from the application environment when a zone starts.
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import ExUnit.CaptureLog

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, SlowMessages}

  setup do
    before = Application.get_env(:bezgelor_world, :zone_slow_message_ms)
    on_exit(fn -> restore(before) end)
    :ok
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_world, :zone_slow_message_ms)
  defp restore(value), do: Application.put_env(:bezgelor_world, :zone_slow_message_ms, value)

  defp start_zone(threshold_ms) do
    Application.put_env(:bezgelor_world, :zone_slow_message_ms, threshold_ms)
    zone_id = System.unique_integer([:positive])
    {:ok, _pid} = InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Slow Zone"})
    on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)

    entity = %Entity{guid: 4242, type: :player, name: "Nameless Probe", position: {0.0, 0.0, 0.0}}
    :ok = Instance.add_entity({zone_id, 1}, entity)
    zone_id
  end

  defp attach do
    me = self()
    id = "slow-messages-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:bezgelor, :zone, :slow_message],
      fn _event, measurements, metadata, _ ->
        send(me, {:slow, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  test "a message's kind is its shape, never its contents" do
    assert SlowMessages.kind({:"$gen_cast", {:player_moved, 1, {0.0, 0.0, 0.0}, nil}}) ==
             {:cast, :player_moved}

    assert SlowMessages.kind(
             {:"$gen_call", {self(), make_ref()}, {:enter, %{}, %{name: "x"}, self()}}
           ) == {:call, :enter}

    assert SlowMessages.kind({:"$gen_call", {self(), make_ref()}, :info}) == {:call, :info}
    assert SlowMessages.kind({:creature_tick, 4, 0}) == {:info, :creature_tick}
    assert SlowMessages.kind(:timeout) == {:info, :timeout}
    assert SlowMessages.kind("a string") == {:info, :other}
    assert SlowMessages.kind({1, 2}) == {:info, :other}
  end

  test "a message the zone takes longer than the threshold over is logged and sent, with its kind only" do
    zone_id = start_zone(50)
    attach()

    log =
      capture_log(fn ->
        :ok = Instance.update_entity({zone_id, 1}, 4242, fn e -> Process.sleep(80) && e end)

        assert_receive {:slow, %{duration_us: us, queue_len: q},
                        %{zone_id: ^zone_id, instance_id: 1, kind: {:call, :update_entity}}},
                       1_000

        assert us >= 80_000
        assert is_integer(q)
      end)

    assert log =~ "[ZoneSlow] zone #{zone_id}/1: call update_entity took"
    refute log =~ "Nameless Probe"
  end

  test "a slow message says how much work and garbage collection it held the zone for" do
    zone_id = start_zone(50)
    attach()

    # Past the zone's first messages, so the snapshot before the slow one is a recent one.
    :ok = Instance.update_entity({zone_id, 1}, 4242, & &1)

    log =
      capture_log(fn ->
        :ok =
          Instance.update_entity({zone_id, 1}, 4242, fn e ->
            # Work: a million reductions' worth of list building; garbage: it is all dropped.
            Enum.reduce(1..300_000, [], fn i, acc -> [i | Enum.take(acc, 1)] end)
            Process.sleep(80)
            e
          end)

        assert_receive {:slow, measurements, %{kind: {:call, :update_entity}}}, 1_000

        assert measurements.reductions > 100_000
        assert measurements.gcs >= 1
        assert is_boolean(measurements.full_sweep)
        assert measurements.heap_words > 0
      end)

    assert log =~ ~r/\(queue \d+, reductions \d+, gc \d+(?: incl\. a full sweep)?, heap \d+ words\)/
  end

  test "a slow message names the spell it was about, and only that message" do
    zone_id = start_zone(50)
    attach()

    log =
      capture_log(fn ->
        :ok =
          Instance.update_entity({zone_id, 1}, 4242, fn e ->
            SlowMessages.note_spell(23_456)
            Process.sleep(80)
            e
          end)

        assert_receive {:slow, _, %{kind: {:call, :update_entity}, spell4_id: 23_456}}, 1_000

        # The next slow message was about no spell: the note does not carry over.
        :ok = Instance.update_entity({zone_id, 1}, 4242, fn e -> Process.sleep(80) && e end)
        assert_receive {:slow, _, %{kind: {:call, :update_entity}, spell4_id: nil}}, 1_000
      end)

    assert log =~ ~r/heap \d+ words, spell 23456\)/
    assert length(Regex.scan(~r/spell 23456/, log)) == 1
  end

  test "a quick message says nothing" do
    zone_id = start_zone(50)

    # Past the zone's first messages and ticks (code loaded on demand in tests can make those slow).
    {:ok, _} = Instance.get_entity({zone_id, 1}, 4242)
    Process.sleep(600)
    attach()
    {:ok, _} = Instance.get_entity({zone_id, 1}, 4242)
    :ok = Instance.update_entity({zone_id, 1}, 4242, & &1)
    refute_receive {:slow, _, _}, 200
  end

  test "off when the threshold is nil" do
    zone_id = start_zone(nil)
    attach()
    :ok = Instance.update_entity({zone_id, 1}, 4242, fn e -> Process.sleep(80) && e end)
    refute_receive {:slow, _, _}, 200
    assert SlowMessages.debug_options(1, 1) == []
  end
end
