defmodule BezgelorWorld.Matching.Board do
  @moduledoc """
  What an addon may show of the group finder's queue: how many players wait for each map, by role,
  and for how long. The client only knows its own request, so an addon has to ask the server.

  **Counts only.** No name, character id, class, level or faction leaves the server: a player who
  queues did not agree to be listed.

  An addon asks over a Global ICComm channel named `channel_name/0`
  (`BezgelorWorld.Handler.FieldKitHandler`), with the Field Kit's JSON protocol
  (`BezgelorWorld.FieldKit.Protocol`) and one op:

      {"v": 1, "id": 7, "op": "queue.status"}
      {"v": 1, "re": 7, "ok": true, "lines": [], "data": {"players": 3, "maps": [
        {"map": 10, "world": 382, "name": "Stormtalon's Lair", "type": 1, "veteran": false,
         "players": 3, "tank": 1, "healer": 0, "dps": 3, "offers": {"dps": 2, "tank+dps": 1},
         "waited": 95}]}}

    * `players` (top level) counts each player once, however many maps they wait for.
    * A row counts the players who would take that map. A player who picked several maps, or the
      random queue, is in the row of each, so the rows add up to more than the total.
    * `offers` counts the players by the roles they offer together, each player once: `"tank+dps": 1` is
      one player who would take either.
    * `tank`, `healer` and `dps` count who offers the role; a player who offers two is in both.
    * The role counts are left out where the match type has no roles (expeditions, PvP).
    * `waited` is the longest wait in seconds, `type` the match type's number (`Matching.Rules`).

  A request that asks not to find others (the "Don't find others" box) is not counted: nobody can
  join it.
  """

  import Bitwise, only: [&&&: 2]

  alias BezgelorWorld.FieldKit.Protocol
  alias BezgelorWorld.Matching.{Manager, Roles, Rules}

  @channel_name "BezgelorLFG"
  # "LF" in the top bytes, as the Field Kit's ids carry "FK". One id for everybody: an answer goes to
  # the connection that asked, so the id tells nobody apart, and nothing is kept per player.
  @channel_id 0x4C46_0000_0000_0001

  @doc "The ICComm channel an addon joins to ask."
  @spec channel_name() :: String.t()
  def channel_name, do: @channel_name

  @doc "The channel's id."
  @spec channel_id() :: pos_integer()
  def channel_id, do: @channel_id

  @doc "The answer (JSON) to one message on the channel."
  @spec answer(binary()) :: binary()
  def answer(text) do
    case Protocol.decode(text) do
      {:ok, %{op: "queue.status", id: id}} ->
        case Manager.board() do
          %{players: _} = board -> Protocol.ok(id, board)
          {:error, _} -> Protocol.error(id, "failed", "The group finder is not running.")
        end

      {:ok, %{op: op, id: id}} ->
        Protocol.error(id, "unknown_op", "This channel does not know #{inspect(op)}.", %{
          ops: ["queue.status"]
        })

      {:error, id, code, message, extra} ->
        Protocol.error(id, code, message, extra)
    end
  end

  @doc "The counts of a `Matching.Core` state at `now` (its monotonic ms)."
  @spec summary(BezgelorWorld.Matching.Core.t(), integer()) :: map()
  def summary(core, now) do
    entries = for {_id, e} <- core.entries, not e.solo_match?, do: e

    rows =
      for(e <- entries, map_id <- Enum.uniq(e.map_ids), do: {map_id, e})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.flat_map(fn {map_id, entries} ->
        case core.opts.map.(map_id) do
          nil -> []
          map -> [row(map, entries, now)]
        end
      end)
      |> Enum.sort_by(&{&1.type, &1.map})

    %{
      players: entries |> Enum.flat_map(& &1.members) |> Enum.uniq_by(& &1.cid) |> length(),
      maps: rows
    }
  end

  # A player has at most one request per match type, and a map is of one type: nobody is in a row twice.
  defp row(map, entries, now) do
    members = Enum.flat_map(entries, & &1.members)
    oldest = entries |> Enum.map(& &1.queued_at) |> Enum.min()

    row = %{
      map: map.id,
      world: map.world_id,
      name: map.name,
      type: map.match_type,
      veteran: map.veteran?,
      players: length(members),
      waited: div(max(now - oldest, 0), 1_000)
    }

    if Rules.composition_enforced?(map.match_type) do
      Map.merge(row, %{
        tank: offering(members, Roles.tank()),
        healer: offering(members, Roles.healer()),
        dps: offering(members, Roles.dps()),
        offers: Enum.frequencies_by(members, &(&1.roles |> Roles.names() |> Enum.join("+")))
      })
    else
      row
    end
  end

  defp offering(members, role), do: Enum.count(members, &((&1.roles &&& role) != 0))
end
