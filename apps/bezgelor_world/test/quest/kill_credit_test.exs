defmodule BezgelorWorld.Quest.KillCreditTest do
  @moduledoc """
  Tougher creatures advance a dynamic (per mille) kill objective more (`BezgelorWorld.Quest.KillCredit`).

  A kill is worth the creature's XpMultiplier / (0.5 * count): a Grunt is one of the count.

  "Indigenous Intelligence" (3668, objective 4791: KillTargetGroups, count 5) is the retail evidence
  for the scale: a Skeech Scratcher (Challenger) gives 40%, a Skeech Diviner (Minion) 12%. "Choppin'
  Down Stumpkins" (4029, objective 5287, count 5) is the evidence for the ratio of Minion to Grunt: in
  a 2014 recording (https://youtu.be/a_QvfqBTmHo?t=1308) a Pinewrath Barktooth gives 22% and a
  Pinewrath Trunksplitter 37%, 0.3 : 0.5 (on that patch's scale, 100% = 1.35).

  The second half checks every dynamic kill objective of the client data (about 500, all of whose
  targets are known creatures): no kill is worth 0 or more than the objective, and no target needs
  more than 2.5 times the objective's count in kills (a Fodder, 0.2).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, KillCredit, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @down_stumpkins 4029
  @objective 5287
  # Algoroc, Grim Valley: Minion (XpMultiplier 0.3) and Grunt (0.5).
  @barktooth 20_931
  @trunksplitter 20_932

  @indigenous_intelligence 3668
  # Northern Wilds, Coldburrow Cavern: Challenger (1.0) and Minion (0.3).
  @scratcher 11_910
  @diviner 11_907
  # Algoroc (Emergency Extraction 4785): Superior (1.75).
  @devastator 17_693

  # QuestObjectiveTypes a kill advances and `Info.dynamic?/1` counts in per mille.
  @kill_types [2, 8, 15, 16, 46]
  # Of those, the ones whose `data` may be a creature (KillCreature, Unknown15, KillCreature2).
  @creature_types [2, 15, 46]

  defp player(quest_id) do
    {:ok, info} = Info.get(quest_id)
    objectives = List.duplicate(0, length(info.objectives))

    %{
      character: %{id: nil, level: 11},
      guid: 1,
      quests: QuestLog.new([%{id: quest_id, state: 1, objectives: objectives}])
    }
  end

  defp kill_all(player, creatures) do
    Enum.map_reduce(creatures, player, fn creature, player ->
      {player, _out} = PlayerQuests.creature_killed(player, creature)
      quest = Enum.find(QuestLog.active(player.quests), &(&1.id == @down_stumpkins))
      {{hd(quest.objectives), quest.state}, player}
    end)
    |> elem(0)
  end

  # Kills `creatures` one after another on objective `objective_id` of `quest_id` (earlier steps done)
  # and returns the progress after each.
  defp kill_on(quest_id, objective_id, creatures) do
    {:ok, info} = Info.get(quest_id)
    index = Enum.find_index(info.objectives, &(&1.id == objective_id))

    start =
      info.objectives
      |> Enum.with_index()
      |> Enum.map(fn {o, i} -> if i < index, do: Info.max_progress(o), else: 0 end)

    creatures
    |> Enum.map_reduce(QuestLog.new([%{id: quest_id, state: 1, objectives: start}]), fn c, log ->
      {:ok, log, _events} =
        QuestLog.objective_update_matching(
          log,
          fn id, o -> id == quest_id and o.id == objective_id end,
          {:kill, c}
        )

      {QuestLog.objective_progress(log, quest_id, index), log}
    end)
    |> elem(0)
  end

  describe "Indigenous Intelligence (retail observation)" do
    test "the objective is a dynamic KillTargetGroups step of count 5 that both Skeech advance" do
      {:ok, info} = Info.get(@indigenous_intelligence)
      objective = Enum.find(info.objectives, &(&1.id == 4791))
      assert {objective.type, objective.count} == {8, 5}
      assert Info.dynamic?(objective)

      for creature <- [@scratcher, @diviner],
          do: assert(objective.data in Relations.target_groups(creature))
    end

    test "a Skeech Scratcher is worth 40% and a Skeech Diviner 12%, as observed" do
      {:ok, info} = Info.get(@indigenous_intelligence)
      objective = Enum.find(info.objectives, &(&1.id == 4791))

      assert_in_delta KillCredit.weight(@scratcher), 1.0, 1.0e-6
      assert_in_delta KillCredit.weight(@diviner), 0.3, 1.0e-6
      assert KillCredit.permille(objective, @scratcher) == 400
      assert KillCredit.permille(objective, @diviner) == 120
    end

    test "three Scratchers or nine Diviners complete it" do
      assert kill_on(@indigenous_intelligence, 4791, List.duplicate(@scratcher, 3)) ==
               [400, 800, 1000]

      progress = kill_on(@indigenous_intelligence, 4791, List.duplicate(@diviner, 9))
      assert Enum.at(progress, 7) == 960
      assert List.last(progress) == 1000
    end
  end

  describe "Choppin' Down Stumpkins (retail recording, ratio)" do
    test "the objective is a dynamic KillTargetGroups step of count 5 that both creatures advance" do
      {:ok, info} = Info.get(@down_stumpkins)
      [objective] = info.objectives
      assert {objective.id, objective.type, objective.count} == {@objective, 8, 5}
      assert Info.dynamic?(objective)

      for creature <- [@barktooth, @trunksplitter],
          do:
            assert(
              10_249 in Relations.target_groups(creature) or
                1289 in Relations.target_groups(creature)
            )
    end

    test "a Barktooth and a Trunksplitter are worth 0.3 : 0.5, the 22 : 37 of the recording" do
      {:ok, info} = Info.get(@down_stumpkins)
      [objective] = info.objectives

      assert_in_delta KillCredit.weight(@barktooth), 0.3, 1.0e-6
      assert_in_delta KillCredit.weight(@trunksplitter), 0.5, 1.0e-6
      # On the final scale (a Grunt is one of 5): 12% and 20%.
      assert KillCredit.permille(objective, @barktooth) == 120
      assert KillCredit.permille(objective, @trunksplitter) == 200
    end

    test "Barktooth, Trunksplitter, Barktooth, Trunksplitter read 12%, 32%, 44%, 64%" do
      progress =
        kill_all(player(@down_stumpkins), [@barktooth, @trunksplitter, @barktooth, @trunksplitter])

      assert Enum.map(progress, &elem(&1, 0)) == [120, 320, 440, 640]
      assert Enum.map(progress, &elem(&1, 1)) == [1, 1, 1, 1]
    end

    test "five Trunksplitters complete the quest, as do nine Barktooths" do
      progress = kill_all(player(@down_stumpkins), List.duplicate(@trunksplitter, 5))
      assert List.last(progress) == {1000, QuestLog.state(:achieved)}

      assert {960, _} =
               List.last(kill_all(player(@down_stumpkins), List.duplicate(@barktooth, 8)))

      assert {1000, _} =
               List.last(kill_all(player(@down_stumpkins), List.duplicate(@barktooth, 9)))
    end

    test "switched off, every kill is a fifth again" do
      Application.put_env(:bezgelor_world, :weighted_kill_credit, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :weighted_kill_credit) end)

      progress = kill_all(player(@down_stumpkins), [@barktooth, @trunksplitter, @barktooth])
      assert Enum.map(progress, &elem(&1, 0)) == [200, 400, 600]
    end
  end

  describe "kills needed by rank and count" do
    # Kills of one rank that complete a dynamic objective of the count in the first column, with the
    # XpMultipliers Fodder 0.2, Minion 0.3, Grunt 0.5, Challenger 1.0, Superior 1.75, Prime 3.2 and a
    # group boss's 25.0. Before the weighting every row was its count; now the Grunt column is.
    @weights [0.2, 0.3, 0.5, 1.0, 1.75, 3.2, 25.0]
    @table %{
      3 => [8, 5, 3, 2, 1, 1, 1],
      4 => [10, 7, 4, 2, 2, 1, 1],
      5 => [13, 9, 5, 3, 2, 1, 1],
      6 => [15, 10, 6, 3, 2, 1, 1],
      8 => [20, 14, 8, 4, 3, 2, 1],
      10 => [25, 17, 10, 5, 3, 2, 1],
      12 => [30, 20, 12, 6, 4, 2, 1],
      20 => [50, 34, 20, 10, 6, 4, 1]
    }

    test "the weights are the creatures' XpMultipliers" do
      for {creature, want} <- [
            {@diviner, 0.3},
            {@trunksplitter, 0.5},
            {@scratcher, 1.0},
            {@devastator, 1.75}
          ],
          do: assert_in_delta(KillCredit.weight(creature), want, 1.0e-6)
    end

    for {count, kills} <- @table do
      test "count #{count}: #{inspect(kills)} kills for weights #{inspect(@weights)}" do
        got = Enum.map(@weights, &KillCredit.kills_needed(&1, unquote(count)))
        assert got == unquote(kills)
      end
    end

    test "a Grunt is one of the count, for every count from 2 to 20" do
      for count <- 2..20 do
        assert KillCredit.kills_needed(0.5, count) == count, "count #{count}"
      end
    end
  end

  describe "every dynamic kill objective" do
    # {quest id, objective, [creature ids a kill of which advances it]} for every dynamic kill
    # objective: its `data` as a creature, or the creatures of its TargetGroup (groups of groups
    # included, `Relations.target_groups/1`).
    defp corpus do
      :persistent_term.get({__MODULE__, :corpus}, nil) ||
        (
          by_group =
            Store.list(:creatures)
            |> Enum.reduce(%{}, fn creature, acc ->
              id = Map.get(creature, :id)

              Enum.reduce(Relations.target_groups(id), acc, fn group, acc ->
                Map.update(acc, group, [id], &[id | &1])
              end)
            end)

          corpus =
            for q <- Store.list(:quests),
                {:ok, info} <- [Info.get(q.id)],
                objective <- info.objectives,
                objective.type in @kill_types,
                Info.dynamic?(objective),
                targets =
                  Enum.uniq(
                    Map.get(by_group, objective.data, []) ++
                      if(
                        objective.type in @creature_types and
                          match?({:ok, _}, Store.get(:creatures, objective.data)),
                        do: [objective.data],
                        else: []
                      )
                  ),
                targets != [],
                do: {info.id, objective, targets}

          :persistent_term.put({__MODULE__, :corpus}, corpus)
          corpus
        )
    end

    defp weighted(corpus) do
      for {quest_id, objective, targets} <- corpus,
          creature <- targets,
          permille = KillCredit.permille(objective, creature),
          permille != nil,
          do: {quest_id, objective, creature, permille}
    end

    test "there are well over 100 of them, and most of their targets have a difficulty weight" do
      corpus = corpus()
      assert length(corpus) > 100, "dynamic kill objectives with targets: #{length(corpus)}"

      objectives_weighted =
        weighted(corpus) |> Enum.uniq_by(fn {_q, o, _c, _p} -> o.id end) |> length()

      assert objectives_weighted > 100,
             "objectives with a weighted target: #{objectives_weighted}"
    end

    test "every kill is worth between 1 per mille and the whole objective" do
      bad = for {q, o, c, p} <- weighted(corpus()), p < 1 or p > 1000, do: {q, o.id, c, p}
      assert bad == []
    end

    test "no target needs more than 2.5 times the objective's count in kills (a Fodder)" do
      too_many =
        for {q, o, c, p} <- weighted(corpus()),
            kills = div(1000 + p - 1, p),
            kills > Float.ceil(2.5 * o.count),
            do: {q, o.id, o.count, c, kills}

      assert too_many == []
    end

    test "killing any one target over and over completes the objective and never passes 1000" do
      for {quest_id, objective, creature, permille} <-
            weighted(corpus())
            |> Enum.uniq_by(fn {_q, o, c, _p} -> {o.id, KillCredit.weight(c)} end) do
        {:ok, info} = Info.get(quest_id)
        index = Enum.find_index(info.objectives, &(&1.id == objective.id))
        # Earlier steps done, so a sequential objective can move.
        start =
          info.objectives
          |> Enum.with_index()
          |> Enum.map(fn {o, i} -> if i < index, do: Info.max_progress(o), else: 0 end)

        log = QuestLog.new([%{id: quest_id, state: 1, objectives: start}])
        kills = div(1000 + permille - 1, permille)

        log =
          Enum.reduce(1..kills, log, fn _, log ->
            {:ok, log, _events} =
              QuestLog.objective_update_matching(
                log,
                fn id, o -> id == quest_id and o.id == objective.id end,
                {:kill, creature}
              )

            log
          end)

        progress = QuestLog.objective_progress(log, quest_id, index)

        assert progress == 1000,
               "quest #{quest_id} objective #{objective.id}: #{kills} kills of #{creature} (#{permille} per mille) give #{progress}"
      end
    end
  end
end
