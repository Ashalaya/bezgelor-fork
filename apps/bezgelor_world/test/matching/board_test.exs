defmodule BezgelorWorld.Matching.BoardTest do
  @moduledoc """
  The group finder's counts for addons (BezgelorWorld.Matching.Board): who is counted in which row,
  that nothing about a player but the roles they offer goes into them, and the ICComm channel they
  are asked on.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ICComm
  alias BezgelorWorld.Handler.FieldKitHandler
  alias BezgelorWorld.Matching.{Board, Core, Manager, Roles, Rules}

  @tank Roles.tank()
  @healer Roles.healer()
  @dps Roles.dps()

  # Classes: Warrior 1 (tank/dps), Esper 3 (healer/dps).
  @warrior 1
  @esper 3

  @dungeon %{
    id: 10,
    game_type_id: 7,
    world_id: 382,
    name: "Test Dungeon",
    match_type: 1,
    team_size: 5,
    min_level: 20,
    max_level: 50,
    type_flags: 0x83,
    veteran?: false,
    prerequisite_id: 0,
    prep_ms: 0,
    match_ms: 0
  }
  @other_dungeon %{@dungeon | id: 11, world_id: 1336, name: "Other Dungeon"}
  @expedition %{
    @dungeon
    | id: 107,
      game_type_id: 78,
      world_id: 3404,
      name: "Test Expedition",
      match_type: 8
  }
  @maps [@dungeon, @other_dungeon, @expedition]

  defp core do
    Core.new(
      map: fn id -> Enum.find(@maps, &(&1.id == id)) end,
      random_pool: fn mt, _levels, _veteran? -> Enum.filter(@maps, &(&1.match_type == mt)) end,
      available?: fn _ -> true end,
      shuffle: & &1
    )
  end

  defp player(cid, class),
    do: %{cid: cid, name: "Secret#{cid}", level: 30, class: class, faction: 166, online: true}

  defp queue(state, player, map_ids, now, opts \\ []) do
    request = %{
      kind: Keyword.get(opts, :kind, :maps),
      party?: Keyword.has_key?(opts, :members),
      player: player,
      members: Keyword.get(opts, :members, [player]),
      match_type: Enum.find(@maps, &(&1.id == hd(map_ids))).match_type,
      map_ids: map_ids,
      game_type_id: 0,
      flags: Keyword.get(opts, :flags, 0),
      roles: Keyword.get(opts, :roles, Roles.eligible(player.class)),
      prime_level: 0
    }

    {state, _effects} = Core.queue(state, request, now)
    state
  end

  defp row(board, map_id), do: Enum.find(board.maps, &(&1.map == map_id))

  describe "summary/2" do
    test "an empty queue has no rows" do
      assert Board.summary(core(), 0) == %{players: 0, maps: []}
    end

    test "a row counts the players of a map and the roles they offer, with the longest wait" do
      board =
        core()
        |> queue(player(1, @warrior), [10], 5_000, roles: @tank)
        |> queue(player(2, @esper), [10], 20_000)
        |> Board.summary(65_000)

      assert board.players == 2

      assert row(board, 10) == %{
               map: 10,
               world: 382,
               name: "Test Dungeon",
               type: 1,
               veteran: false,
               players: 2,
               tank: 1,
               healer: 1,
               dps: 1,
               offers: %{"tank" => 1, "healer+dps" => 1},
               waited: 60
             }
    end

    test "a player who waits for several maps is in each row and once in the total" do
      board =
        core()
        |> queue(player(1, @warrior), [10, 11], 0)
        |> queue(player(2, @warrior), [11], 0, roles: @dps)
        |> queue(player(1, @warrior), [107], 0)
        |> Board.summary(0)

      assert board.players == 2
      assert for(r <- board.maps, do: {r.map, r.players}) == [{10, 1}, {11, 2}, {107, 1}]
    end

    test "the random queue counts for every map it may pick" do
      board = core() |> queue(player(1, @esper), [10], 0, kind: :random) |> Board.summary(0)
      assert for(r <- board.maps, do: {r.map, r.players}) == [{10, 1}, {11, 1}]
    end

    test "every member of a queued group counts" do
      members = [player(1, @warrior), player(2, @esper)]
      state = queue(core(), hd(members), [10], 0, members: members)
      assert Board.summary(state, 0).players == 0, "the role check is not over"

      {state, _} = Core.role_response(state, 1, @tank, true, 0)
      {state, _} = Core.role_response(state, 2, @healer, true, 0)
      assert %{players: 2, tank: 1, healer: 1, dps: 0} = row(Board.summary(state, 0), 10)
    end

    test "a player who offers two roles is one offer, not two" do
      board =
        core()
        |> queue(player(1, @esper), [10], 0)
        |> queue(player(2, @esper), [10], 0)
        |> queue(player(3, @esper), [10], 0, roles: @dps)
        |> Board.summary(0)

      assert %{players: 3, healer: 2, dps: 3, offers: offers} = row(board, 10)
      assert offers == %{"healer+dps" => 2, "dps" => 1}
    end

    test "an expedition has no roles; a request that wants no others is not counted" do
      board = core() |> queue(player(1, @warrior), [107], 0) |> Board.summary(0)
      refute Map.has_key?(row(board, 107), :tank)
      refute Map.has_key?(row(board, 107), :offers)

      alone = queue(core(), player(1, @warrior), [107], 0, flags: Rules.flag(:solo_match))
      assert map_size(alone.entries) == 1
      assert Board.summary(alone, 0) == %{players: 0, maps: []}
    end
  end

  describe "the channel" do
    setup do
      before = :sys.get_state(Manager).core
      now = System.monotonic_time(:millisecond)
      queued = queue(core(), player(9_460_001, @warrior), [10], now)
      :sys.replace_state(Manager, &%{&1 | core: queued})
      on_exit(fn -> :sys.replace_state(Manager, &%{&1 | core: before}) end)
      {:ok, state: %{session_data: %{character_id: 9_460_002, character_name: "Asker"}}}
    end

    defp join(name, state) do
      PacketWriter.new()
      |> PacketWriter.write_bits(ICComm.channel_type(:global), 3)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.to_binary()
      |> FieldKitHandler.join(state)
    end

    # {the message result, the answer decoded (nil without one), its raw text, state}
    defp ask(text, state) do
      {:reply_multi_world_encrypted, [{:server_ic_comm_message_result, result} | rest], state} =
        PacketWriter.new()
        |> PacketWriter.write_bits(Board.channel_id(), 64)
        |> PacketWriter.write_bits(7, 32)
        |> PacketWriter.write_string(text)
        |> PacketWriter.write_wide_string("")
        |> PacketWriter.to_binary()
        |> FieldKitHandler.message(state)

      r = PacketReader.new(result)
      {:ok, _id, r} = PacketReader.read_bits(r, 64)
      {:ok, 7, r} = PacketReader.read_bits(r, 32)
      {:ok, code, _} = PacketReader.read_bits(r, 4)

      answer =
        case rest do
          [] ->
            nil

          [{:server_ic_comm_directed_message, data}] ->
            r = PacketReader.new(data)
            {:ok, id, r} = PacketReader.read_bits(r, 64)
            assert id == Board.channel_id()
            {:ok, answer, _} = PacketReader.read_string(r)
            answer
        end

      {code, answer && Jason.decode!(answer), answer, state}
    end

    @status ~s({"v":1,"id":3,"op":"queue.status"})

    test "opens for a player, without a Field Kit session", %{state: state} do
      {:reply_world_encrypted, :server_ic_comm_channel_join, payload, after_join} =
        join("BezgelorLFG", state)

      r = PacketReader.new(payload)
      {:ok, 1, r} = PacketReader.read_bits(r, 3)
      {:ok, id, r} = PacketReader.read_bits(r, 64)
      {:ok, "BezgelorLFG", _} = PacketReader.read_wide_string(r)
      assert id == Board.channel_id()
      assert after_join == state
    end

    test "answers the counts, and nothing that says who is queued", %{state: state} do
      {code, answer, text, _} = ask(@status, state)
      assert code == ICComm.message_result(:sent)

      assert %{"re" => 3, "ok" => true, "data" => %{"players" => 1, "maps" => [row]}} = answer

      assert Enum.sort(Map.keys(row)) ==
               ~w(dps healer map name offers players tank type veteran waited world)

      assert %{
               "tank" => 1,
               "healer" => 0,
               "dps" => 1,
               "players" => 1,
               "offers" => %{"tank+dps" => 1}
             } = row

      refute text =~ "Secret"
      refute text =~ "9460001"
    end

    test "another op and text that is no request are errors", %{state: state} do
      {_, answer, _, state} = ask(~s({"v":1,"id":4,"op":"bug.status"}), state)
      assert %{"re" => 4, "ok" => false, "error" => %{"code" => "unknown_op"}} = answer
      {_, answer, _, _} = ask("hello", state)
      assert %{"ok" => false, "error" => %{"code" => "bad_request"}} = answer
    end

    test "the eleventh question in ten seconds is throttled", %{state: state} do
      state = Enum.reduce(1..10, state, fn _, st -> @status |> ask(st) |> elem(3) end)
      {code, answer, _, _} = ask(@status, state)
      assert code == ICComm.message_result(:throttled)
      assert %{"re" => 3, "error" => %{"code" => "throttled"}} = answer
    end

    test "a connection without a character gets no answer" do
      {code, answer, _, _} = ask(@status, %{session_data: %{}})
      assert code == ICComm.message_result(:not_in_channel)
      assert answer == nil
    end
  end
end
