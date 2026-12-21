defmodule BezgelorWorld.LiveEvents.WinterfestChainStoreExpiryTest do
  @moduledoc """
  The Chain Store's three-minute-named goal (4539) runs out at the time its client row gives: the row's
  `failureTimeMs` is 300,000 ms, five minutes. The engine's tick decides the expiry from that row
  (`PublicEvent.tick/3` against the objective's activation time), so this test reaches the real expiry
  without waiting for it. A run of the store takes 2:55 to 3:39 in the recordings: all inside the row.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @event 679
  @station 4479
  @timer 4539
  @lose_rule 4540

  defp definition do
    Definitions.parse(%{
      "events" => [
        %{
          "id" => @event,
          "start" => %{"kind" => "script"},
          "anchor" => [434.739, -885.248, 496.667],
          "radius" => 200,
          "sequence" => [[@station]],
          "alongside" => %{"#{@station}" => [@timer, @lose_rule]},
          "succeed_with" => %{"#{@station}" => [@timer]},
          "may_fail" => [@timer, @lose_rule],
          "not_required" => [@timer, @lose_rule]
        }
      ]
    })
    |> Map.get(@event)
  end

  # The timer is active from the moment it is activated (alongside the store, or by its own advance).
  defp active_timer(t0) do
    {e, _out} = PublicEvent.new(Data.template(@event), definition(), t0)

    case e.objectives[@timer].status do
      :active -> e
      :inactive -> e |> PublicEvent.advance(@timer, 1, t0) |> elem(0)
    end
  end

  test "the store's time goal is the client row's five minutes: 4539 is still open at 4:59.999" do
    t0 = 1_000_000
    e = active_timer(t0)

    assert %{failure_ms: 300_000} = Data.objective(@event, @timer)

    {e, _out} = PublicEvent.tick(e, t0 + 299_999)
    assert %{status: :active} = e.objectives[@timer]
  end

  test "the store's time goal runs out at 5:00, and is failed then" do
    t0 = 1_000_000
    e = active_timer(t0)

    {e, _out} = PublicEvent.tick(e, t0 + 300_000)
    assert %{status: :failed} = e.objectives[@timer]
  end
end
