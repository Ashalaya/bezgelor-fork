defmodule BezgelorWorld.Loot.RepeatRequestsTest do
  @moduledoc """
  The client asks for a cash pickup every frame until the grant arrives. Only the first request of a loot id
  goes to the zone: its repeats within `loot_repeat_ms` are dropped at the connection, cost no rate-limit
  token, and a later retry still goes through. A refusal is not a warning.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorProtocol.Handler.PackedWorldHandler
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Zone.Loot

  @world 999_004
  @guid 0x2000_0001

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)

    # A small interaction bucket, so every repeat that is counted shows up.
    configure(loot_repeat_ms: 200, mode: :log, families: %{interaction: {1, 3}})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_protocol, :trust_checks, previous),
        else: Application.delete_env(:bezgelor_protocol, :trust_checks)
    end)

    # This process stands in for the player's zone: it receives the casts.
    {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {@world, 1}, nil)
    {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {@world, 2}, nil)

    handler = "loot-repeat-#{System.unique_integer([:positive])}"
    :telemetry.attach(handler, [:bezgelor, :trust, :rate_limited], &__MODULE__.counted/4, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    state = %{
      connection_type: :world,
      session_data: %{world_id: @world, instance_id: 1, entity_guid: @guid}
    }

    {:ok, state: state}
  end

  def counted(_event, _measurements, _metadata, test), do: send(test, :over_limit)

  defp configure(rate_limit), do: Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: rate_limit)

  # ClientLootItem (owner 32, loot 32, request 1) inside ClientPackedWorld, as the client sends it.
  defp send_loot(state, loot_id) do
    body =
      PacketWriter.new()
      |> PacketWriter.write_bits(77, 32)
      |> PacketWriter.write_bits(loot_id, 32)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    inner = <<0x014F::little-16, body::binary>>
    {:ok, state} = PackedWorldHandler.handle(<<0, byte_size(inner) + 4::little-32, inner::binary>>, state)
    state
  end

  defp casts(acc \\ []) do
    receive do
      {:"$gen_cast", {:loot, _guid, request}} -> casts([request | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp over_limit(n \\ 0) do
    receive do
      :over_limit -> over_limit(n + 1)
    after
      0 -> n
    end
  end

  test "a burst of the same loot id is one zone cast and one rate-limit token", %{state: state} do
    # The largest burst in the production journal copy was 162 messages.
    Enum.reduce(1..162, state, fn _, state -> send_loot(state, 5) end)

    {casts, over} = {casts(), over_limit()}
    IO.puts("162 repeats: #{length(casts)} zone casts, #{over} counted over the rate limit")
    assert casts == [{:loot_item, 5}]
    assert over == 0
  end

  test "other loot ids are not held back", %{state: state} do
    Enum.reduce([5, 6, 5, 6], state, fn id, state -> send_loot(state, id) end)

    assert casts() == [{:loot_item, 5}, {:loot_item, 6}]
  end

  test "a retry after the window goes through, and the repeats in between do not extend it", %{state: state} do
    state = send_loot(state, 5)
    Process.sleep(120)
    state = send_loot(state, 5)
    Process.sleep(120)
    send_loot(state, 5)

    assert casts() == [{:loot_item, 5}, {:loot_item, 5}]
  end

  test "the same id in another zone instance or from another unit is not a repeat", %{state: state} do
    state = send_loot(state, 5)
    state = send_loot(put_in(state.session_data.instance_id, 2), 5)
    state = send_loot(put_in(state.session_data.entity_guid, @guid + 1), 5)
    # And one real repeat of the last, dropped.
    send_loot(state, 5)

    assert casts() == List.duplicate({:loot_item, 5}, 3)
  end

  test "a client naming ever new loot ids cannot grow the remembered pickups", %{state: state} do
    configure(loot_repeat_ms: 60_000, mode: :off)
    state = Enum.reduce(1..500, state, fn id, state -> send_loot(state, id) end)

    assert map_size(state.session_data.loot_asked) <= 64
    # Every one was still sent on.
    assert length(casts()) == 500
  end

  test "a window of 0 turns the filter off", %{state: state} do
    configure(loot_repeat_ms: 0)
    Enum.reduce(1..3, state, fn _, state -> send_loot(state, 5) end)

    assert length(casts()) == 3
  end

  test "a refused pickup is counted but not logged as a warning" do
    handler = "loot-refused-#{System.unique_integer([:positive])}"
    :telemetry.attach(handler, [:bezgelor, :loot, :refused], &__MODULE__.refused/4, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    zone = %{player_info: %{}, zone_id: @world}
    log = capture_log([level: :warning], fn -> assert Loot.request(zone, @guid, {:loot_item, 5}) == zone end)

    assert_received {:refused, %{what: :loot_item, reason: :no_such_loot}}
    # (the loot settings may warn about the missing database here; only the refusal line matters)
    refute log =~ "refused: :no_such_loot"
  end

  def refused(_event, _measurements, metadata, test), do: send(test, {:refused, metadata})
end
