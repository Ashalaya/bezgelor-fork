defmodule BezgelorWorld.Rewards.LoginPacketQueriesTest do
  @moduledoc """
  The reward track packet of a map entry reads the stored state once, however many tracks it
  shows, and says what a read per track said.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, RewardTracks}
  alias BezgelorWorld.Account.{Currencies, Items}
  alias BezgelorWorld.Rewards.{TrackRules, Tracks}
  alias BezgelorWorld.Spell.{Prerequisite, Unit}

  @loyalty 8

  setup do
    {account, character} = account_with_character()
    ctx = %{account_id: account.id, character_id: character.id}

    {:ok, _, _} = Currencies.grant(account.id, @loyalty, 4_500, "gm")
    {:ok, _} = Tracks.add_points(ctx, 17, 300, :challenge)
    Tracks.choose(ctx, 18)
    row = hd(TrackRules.select_rows(TrackRules.get(17), character.id))
    {:ok, _} = RewardTracks.claim(account.id, character.id, 17, row.index)

    {:ok, ctx: ctx}
  end

  test "one read of each table, whatever the number of tracks", %{ctx: ctx} do
    {packet, queries} = count_queries(fn -> Tracks.login_packet(ctx) end)

    assert length(packet.tracks) > 5
    assert queries["reward_track_states"] == 1
    assert queries["account_currencies"] == 1
    assert queries["characters"] == 1
    assert Enum.sum(Map.values(queries)) <= 4
  end

  test "every track says what the stored state gives for it", %{ctx: ctx} do
    rows = Map.new(RewardTracks.list(ctx.account_id, ctx.character_id), &{&1.track_id, &1})
    crp = AccountCurrencies.balance(ctx.account_id, @loyalty)
    character = BezgelorDb.Characters.get_character(ctx.account_id, ctx.character_id)

    met? = fn id ->
      if Items.evaluable?(id), do: Prerequisite.met?(id, Unit.player_facts(character, %{abilities: []})), else: true
    end

    expected =
      for track <- TrackRules.tracks() |> Map.values() |> Enum.sort_by(& &1.id),
          track.type in [TrackRules.loyalty_type(), 0, 1, 3] or Map.has_key?(rows, track.id) do
        row = rows[track.id]

        points =
          if track.type == 2,
            do: Map.get(TrackRules.loyalty_progress(crp), track.id, 0),
            else: (row && row.points) || 0

        active =
          cond do
            track.type == 2 -> TrackRules.loyalty_active(crp) == track.id
            track.type in [0, 1] -> true
            true -> (row && row.active) || false
          end

        %{
          track_id: track.id,
          points: points,
          claimed: (row && row.claimed) || 0,
          unlocked: TrackRules.unlocked_mask(track.costs, points),
          reward_ids: Enum.map(TrackRules.select_rows(track, ctx.character_id, met?), & &1.id),
          active: active
        }
      end

    assert Tracks.login_packet(ctx).tracks == expected
    assert Enum.any?(expected, &(&1.claimed > 0))
    assert Enum.any?(expected, &(&1.active and &1.points > 0))
  end

  # Queries the calling process runs inside `fun`, counted by table.
  defp count_queries(fun) do
    test = self()
    handler = "queries-#{inspect(make_ref())}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _event, _measurements, meta, _ -> if self() == test, do: send(test, {handler, meta.source}) end,
      nil
    )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, drain(handler, %{})}
  end

  defp drain(handler, counts) do
    receive do
      {^handler, source} -> drain(handler, Map.update(counts, source, 1, &(&1 + 1)))
    after
      0 -> counts
    end
  end
end
