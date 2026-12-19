defmodule BezgelorWorld.Progress.AchievementPointsTest do
  @moduledoc """
  The points the client shows equal the points earned (#2211).

  `shown/1` counts as the client does: for every completed row in a ServerAchievementInit or
  ServerAchievementUpdate it adds the achievement's points to a total, whether or not it had the
  row already, and the total starts over only with a new connection.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, MemoryStore}
  alias Ecto.Adapters.SQL.Sandbox

  @character_id 7211
  @diploma 5986
  @parts [5983, 5984, 5985]

  setup do
    # Starting a tracker reads the character's tradeskills.
    owner = Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      Progress.stop(@character_id)
      MemoryStore.reset(@character_id)
      Sandbox.stop_owner(owner)
    end)

    :ok
  end

  defp character,
    do: %{
      id: @character_id,
      name: "Points",
      level: 25,
      race: 1,
      class: 1,
      faction_id: 167,
      active_path: 0,
      world_id: 426,
      world_zone_id: 0
    }

  defp connection do
    test = self()
    spawn_link(fn -> forward(test) end)
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, self(), opcode, data})
    end

    forward(test)
  end

  # What the world entry handler does, the first time and after every world change.
  defp enter_world(conn) do
    {:ok, _} = Progress.start_tracker(conn, character())
    Progress.send_initial(@character_id)
  end

  defp earned do
    {:ok, state} = Progress.state(@character_id)
    Achievements.points(state.achievements)
  end

  # The completed achievement ids `conn` was sent, in order, repeats included.
  defp completed_rows(conn, acc \\ []) do
    receive do
      {:sent, ^conn, :server_achievement_list, data} ->
        completed_rows(conn, acc ++ rows(PacketReader.new(data)))

      {:sent, ^conn, :server_achievement_update, data} ->
        {:ok, deleted, reader} = PacketReader.read_bits(PacketReader.new(data), 1)
        completed_rows(conn, acc ++ if(deleted == 1, do: [], else: rows(reader)))
    after
      200 -> acc
    end
  end

  defp rows(reader) do
    {:ok, count, reader} = PacketReader.read_bits(reader, 32)

    {ids, _} =
      Enum.reduce(List.duplicate(nil, count), {[], reader}, fn _, {ids, r} ->
        {:ok, id, r} = PacketReader.read_bits(r, 15)
        {:ok, _data0, r} = PacketReader.read_bits(r, 32)
        {:ok, _data1, r} = PacketReader.read_bits(r, 32)
        {:ok, date, r} = PacketReader.read_bits(r, 64)
        {if(date == 0, do: ids, else: ids ++ [id]), r}
      end)

    ids
  end

  defp shown(ids), do: ids |> Enum.map(&Achievements.points_of/1) |> Enum.sum()

  test "changing worlds does not add the points again" do
    conn = connection()
    enter_world(conn)
    for id <- @parts, do: Progress.command(@character_id, {:grant_achievement, id})
    for _ <- 1..4, do: enter_world(conn)

    earned = earned()
    assert earned >= 55
    ids = completed_rows(conn)
    assert Enum.count(ids, &(&1 == @diploma)) == 1
    assert shown(ids) == earned
  end

  test "what completes as the tracker starts is told once" do
    conn = connection()
    enter_world(conn)
    earned = earned()
    assert earned > 0
    ids = completed_rows(conn)
    assert ids == Enum.uniq(ids)
    assert shown(ids) == earned
  end

  test "a relog gets the whole list again" do
    first = connection()
    enter_world(first)
    for id <- @parts, do: Progress.command(@character_id, {:grant_achievement, id})
    Progress.stop(@character_id)

    second = connection()
    enter_world(second)
    earned = earned()
    ids = completed_rows(second)
    assert @diploma in ids
    assert shown(ids) == earned
  end
end
