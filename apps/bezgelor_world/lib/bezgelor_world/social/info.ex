defmodule BezgelorWorld.Social.Info do
  @moduledoc """
  ClientPlayerInfoRequest: who is this character (NexusForever's CharacterServer
  `PlayerInfoRequestHandler` and the world server's `PlayerInfoResponseHandler`).

  The friends list, the group frame, mail, the loot and bank logs and the
  maker line on items know characters only by id and ask for their names. The
  answer is the basic response (name, faction) for the default, social, loot,
  bank-log, maker and pvp requests and the full one (also path, class, level
  and when the character was last online) for the friend, rival and
  neighbour requests. "Online" is "no last-online time" (the FriendsList addon
  tests `fLastOnline == 0`).

  Designed: a character that made itself invisible (`Social.Friends`, account
  presence) is answered as offline unless the asker is on the same account or
  a friend of it. Offline ages are positive in the world service. The packet
  writer converts them to negative offsets from the client's current time.
  """

  alias BezgelorDb.Friendships
  alias BezgelorProtocol.Packets.World.{ClientPlayerInfoRequest, ServerPlayerInfoFullResponse}
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Friends, Presence}
  alias BezgelorWorld.Social.Friends.Core

  @not_found 1

  @doc """
  The full answer to `request` (a `ClientPlayerInfoRequest`) from `asker` (a
  Presence record, or `%{character_id, account_id}`). The basic answers
  (also for mail senders) are `Handler.PlayerInfoHandler.basic_response/1`.
  """
  @spec full(map(), struct()) :: struct()
  def full(asker, %ClientPlayerInfoRequest{id: id}) do
    case lookup(asker, id) do
      nil ->
        %ServerPlayerInfoFullResponse{result_code: @not_found, realm_id: Social.realm_id(), id: id}

      info ->
        %ServerPlayerInfoFullResponse{
          realm_id: Social.realm_id(),
          id: id,
          name: info.name,
          faction: info.faction,
          path: info.path,
          class: info.class,
          level: info.level,
          last_online_days: info.last_online_days
        }
    end
  end

  defp lookup(asker, id) do
    case Presence.get(id) do
      %{} = record ->
        if visible?(record, asker) do
          %{
            name: record.name,
            faction: record.faction,
            path: record.path,
            class: record.class,
            level: record.level,
            last_online_days: nil
          }
        else
          offline(Friendships.character(id))
        end

      nil ->
        offline(Friendships.character(id))
    end
  end

  defp visible?(%{presence: 3} = record, asker),
    do: record.account_id == asker.account_id or Friends.friend?(record.character_id, asker.character_id)

  defp visible?(_record, _asker), do: true

  defp offline(nil), do: nil

  defp offline(character) do
    %{
      name: character.name,
      faction: character.faction_id,
      path: character.active_path || 0,
      class: character.class,
      level: character.level,
      last_online_days: Core.days_offline(character.last_online, DateTime.utc_now())
    }
  end
end
