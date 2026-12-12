defmodule BezgelorWorld.Quest.DesignedCalls do
  @moduledoc """
  Communicator calls that our client's CommunicatorMessages lacks and the server rings itself
  (`apps/bezgelor_data/priv/data/designed_calls.json`, a designed value with its basis).

  The client can only ring calls it has a row for, and the server cannot make it play one
  (ServerCommunicatorMessage names a row id). What a call does for a quest with Quest2 flag 0x400 is
  make it Mentioned, so its giver offers it. The quests of these records carry the unmeetable
  Prerequisite 6232 (Level < 1) and so do their M.A.C.s, so the client offers no dialog for them (the
  M.A.C. answered with interaction type 0x2A, Trainer; dev log 2026-12-10 22:31). The call therefore
  starts the quest directly (`BezgelorWorld.Zone.PlayerQuests.designed_calls/2`: Accepted, and with no
  objectives Achieved at once), and talking to its receiver hands it in (`PlayerQuests.interacted/4`). A record has the fields of a CommunicatorMessages
  row and meets the player's conditions the same way (`Communicator.meets?/2`). A missing file means no
  designed calls.
  """

  require Logger

  @file_name "designed_calls.json"

  @doc "The records, as rows `Communicator.meets?/2` reads."
  @spec all() :: [map()]
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        loaded = load()
        :persistent_term.put({__MODULE__, :all}, loaded)
        loaded

      loaded ->
        loaded
    end
  end

  @doc "The quests the designed calls start."
  @spec quest_ids() :: [non_neg_integer()]
  def quest_ids, do: for(c <- all(), id = Map.get(c, :questIdDelivered), is_integer(id), do: id)

  @doc "Is `quest_id` one a designed call starts?"
  @spec quest?(non_neg_integer()) :: boolean()
  def quest?(quest_id), do: quest_id in quest_ids()

  @doc """
  The Quest2 columns a record replaces for the quest it delivers, as `%{quest_id => %{column => value}}`.
  Only `questPrerequisiteId` is read: a record can replace the quest's own Prerequisite (8944's 6232,
  "Level < 1", which no character meets). This is a quest-level change for that quest alone, so no
  other quest's gate is touched (`BezgelorWorld.Quest.Info.build/1`).
  """
  @spec quest_overrides() :: %{non_neg_integer() => %{atom() => integer()}}
  def quest_overrides do
    for c <- all(),
        Map.has_key?(c, :questPrerequisiteId),
        quest_id = Map.get(c, :questIdDelivered),
        is_integer(quest_id),
        into: %{} do
      {quest_id, %{prerequisiteId: c.questPrerequisiteId}}
    end
  end

  @doc false
  def parse(%{"calls" => calls}) do
    keys = ~w(questIdDelivered worldZoneId worldId minLevel maxLevel factionId raceId classId
              quest00 state00 quest01 state01 quest02 state02 prerequisiteId questPrerequisiteId)a

    for c <- calls do
      row = for k <- keys, v = c[Atom.to_string(k)], is_integer(v), into: %{}, do: {k, v}
      Map.put(row, :id, c["id"])
    end
  end

  def parse(_), do: []

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      calls = parse(json)
      # The protocol app holds the start of these quests while a teleport is unconfirmed (HeldCalls).
      BezgelorProtocol.HeldCalls.put_designed_quests(
        for(c <- calls, id = Map.get(c, :questIdDelivered), is_integer(id), do: id)
      )

      Logger.info("[Quest] #{length(calls)} designed communicator calls")
      calls
    else
      error ->
        Logger.warning("[Quest] No designed calls (#{path}): #{inspect(error)}")
        []
    end
  end
end
