defmodule BezgelorWorld.E2E.QuestAfterInstanceSessionTest do
  @moduledoc """
  A quest in progress goes on after a run through the group finder, and is still in the log after a relog.

  Report 1385: "Byway Patrol" (9964, Dominion, Blighthaven) could not be progressed after Protogames Academy and was gone
  after a relog. It is a daily (`questRepeatPeriodEnum` 1), so a character who did it on an earlier day has a
  completion in the quest history while the new attempt is in progress, and every zone load reads both.

  Five headless clients: the Esper takes the quest in Blighthaven and kills one Corrupted Girrok (objective 2), the group
  queues for Protogames Academy and enters, the Esper leaves with the Leave button, kills another and logs in again.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Quests, Repo}
  alias BezgelorDb.Schema.QuestHistory
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Matching.{Core, Manager}
  alias BezgelorWorld.Quest.DbStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @quest 9964
  @girrok 54_596
  @girrok_objective 2
  @blighthaven 1061
  @byway {2610.0, -961.5, -5965.0}
  @academy 3173
  @academy_map 70
  @dungeon 1

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_quest_after_instance_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_quest_after_instance_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_quest_after_instance_listener)}
  end

  setup do
    # The server's own quest store: the history and the new attempt are two tables (the suite's
    # default, MemoryStore, keeps one entry per quest).
    previous = Application.fetch_env!(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :quest_store, previous)
      :sys.replace_state(Manager, fn s -> %{s | core: Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    players =
      for {class, n} <- Enum.with_index(GroupRun.classes(), 1) do
        opts = if class == 3, do: [at: {@blighthaven, 2227, @byway}], else: []
        GroupRun.player("Byway", n, class, 50, 166, opts)
      end

    {:ok, players: players}
  end

  test "a daily done on an earlier day and taken again", ctx do
    long_ago = DateTime.utc_now() |> DateTime.add(-10, :day) |> DateTime.truncate(:second)

    %QuestHistory{}
    |> QuestHistory.changeset(%{
      character_id: esper(ctx.players).character.id,
      quest_id: @quest,
      completed_at: long_ago,
      last_completion: long_ago
    })
    |> Repo.insert!()

    quest_survives_the_instance(ctx)
    assert Quests.completion_count(esper(ctx.players).character.id, @quest) == 1
  end

  test("a daily taken for the first time", ctx, do: quest_survives_the_instance(ctx))

  defp quest_survives_the_instance(%{port: port, players: players}) do
    p = esper(players)
    {leader, members} = GroupRun.logged_in_group(port, players)

    {c, others} = List.pop_at(members, 1)
    c = TestClient.send_packet(c, :client_quest_accept, accept())
    {c, _} = TestClient.expect(c, :server_quest_state_change)
    {c, before} = kill_girrok(c, p)
    assert before in 1..999

    all =
      GroupRun.enter_by_finder(
        [leader | List.insert_at(others, 1, c)],
        players,
        @dungeon,
        @academy_map,
        @academy
      )

    c = Enum.at(all, 2)
    c = TestClient.send_packet(c, :client_matching_match_leave, <<>>)
    {c, _} = TestClient.expect(c, :server_matching_match_left, 15_000)
    {c, @blighthaven} = GroupRun.change_world(c)
    c = GroupRun.loaded(c)

    {c, progress} = kill_girrok(c, p)
    assert progress > before
    TestClient.close(c)

    GroupRun.until(
      fn -> Instance.get_entity({@blighthaven, 1}, EntityId.player(p.character.id)) == :error end,
      "the logout"
    )

    c = GroupRun.enter(port, p, keep: true)
    {c, list} = TestClient.expect(c, :server_quest_init)
    assert %{state: 1, objectives: [0, 0, ^progress, 0]} = active_quests(list)[@quest]

    Enum.each([c | List.delete_at(all, 2)], &TestClient.close/1)
  end

  defp esper(players), do: Enum.find(players, &(&1.character.class == 3))

  # (Five stand within 200 m: two for each test, as they stay dead for five minutes.)
  # A girrok near the player dies to the player: the objective's progress (per mille) as the client is told it.
  defp kill_girrok(client, p) do
    zone = {@blighthaven, 1}

    girrok =
      GroupRun.until(
        fn ->
          zone
          |> Instance.creatures_in_range(@byway, 200.0)
          |> Enum.find(&(&1.entity.creature_id == @girrok))
        end,
        "a girrok on the byway"
      )

    client = TestClient.clear(client)

    {:ok, :killed, _} =
      Instance.damage_creature(
        zone,
        girrok.entity.guid,
        EntityId.player(p.character.id),
        100_000_000
      )

    {client, update} = TestClient.expect(client, :server_quest_objective_update, 15_000)

    {:ok, @quest, r} = PacketReader.read_bits(PacketReader.new(update), 15)
    {:ok, @girrok_objective, r} = PacketReader.read_uint32(r)
    {:ok, progress, _} = PacketReader.read_uint32(r)
    {client, progress}
  end

  defp accept do
    PacketWriter.new()
    |> PacketWriter.write_bits(300, 9)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(@quest, 15)
    |> PacketWriter.to_binary()
  end

  # The active quests of a ServerQuestInit by id.
  defp active_quests(payload) do
    {_completed, r} = list(PacketReader.new(payload), &fields(&1, [15, 1]))
    {_inactive, r} = list(r, &fields(&1, [15, 4]))

    {active, _} =
      list(r, fn r ->
        {[id, state, _objective, _flags], r} = fields(r, [15, 4, 32, 32])
        {objectives, r} = list(r, &fields(&1, [32]))
        {_timers, r} = fields(r, List.duplicate(32, length(objectives) + 1))
        {{id, %{state: state, objectives: List.flatten(objectives)}}, r}
      end)

    Map.new(active)
  end

  defp list(r, read) do
    {[count], r} = fields(r, [32])
    Enum.map_reduce(List.duplicate(nil, count), r, fn _, r -> read.(r) end)
  end

  defp fields(r, widths) do
    Enum.map_reduce(widths, r, fn bits, r ->
      {:ok, value, r} = PacketReader.read_bits(r, bits)
      {value, r}
    end)
  end
end
