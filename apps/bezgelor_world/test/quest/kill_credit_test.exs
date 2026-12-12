defmodule BezgelorWorld.Quest.KillCreditTest do
  @moduledoc """
  Tougher creatures advance a dynamic (per mille) kill objective more (`BezgelorWorld.Quest.KillCredit`).

  "Choppin' Down Stumpkins" (4029, objective 5287: KillTargetGroups over TargetGroup 10249, count 5) is
  the retail evidence: in a recording (https://youtu.be/a_QvfqBTmHo?t=1308) the kills read 22%, 59%,
  81%, Completed, a Pinewrath Barktooth giving 22% and a Pinewrath Trunksplitter 37%.

  The second half checks every dynamic kill objective of the client data (about 500, all of whose
  targets are known creatures): no kill is worth 0 or more than the objective, and no target needs
  more than twice the objective's count in kills.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, KillCredit, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @down_stumpkins 4029
  @objective 5287
  # Algoroc, Grim Valley: difficulty 2 (weight 0.3) and difficulty 3 (weight 0.5).
  @barktooth 20_931
  @trunksplitter 20_932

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

  describe "Choppin' Down Stumpkins (retail recording)" do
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

    test "a Barktooth is worth 22% and a Trunksplitter 37%, as in the recording" do
      {:ok, info} = Info.get(@down_stumpkins)
      [objective] = info.objectives

      assert_in_delta KillCredit.weight(@barktooth), 0.3, 1.0e-6
      assert_in_delta KillCredit.weight(@trunksplitter), 0.5, 1.0e-6
      assert KillCredit.permille(objective, @barktooth) == 222
      assert KillCredit.permille(objective, @trunksplitter) == 370
    end

    test "Barktooth, Trunksplitter, Barktooth read 22%, 59%, 81%, and the fourth kill completes the quest" do
      progress =
        kill_all(player(@down_stumpkins), [@barktooth, @trunksplitter, @barktooth, @trunksplitter])

      # The tracker shows per mille / 10, rounded down: 22%, 59%, 81%.
      assert Enum.map(progress, &elem(&1, 0)) == [222, 592, 814, 1000]
      assert Enum.map(progress, &elem(&1, 1)) == [1, 1, 1, QuestLog.state(:achieved)]
    end

    test "five Barktooths are needed, three Trunksplitters are enough" do
      assert {1000, _} =
               List.last(kill_all(player(@down_stumpkins), List.duplicate(@barktooth, 5)))

      assert {888, _} =
               List.last(kill_all(player(@down_stumpkins), List.duplicate(@barktooth, 4)))

      assert {1000, _} =
               List.last(kill_all(player(@down_stumpkins), List.duplicate(@trunksplitter, 3)))
    end

    test "switched off, every kill is a fifth again" do
      Application.put_env(:bezgelor_world, :weighted_kill_credit, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :weighted_kill_credit) end)

      progress = kill_all(player(@down_stumpkins), [@barktooth, @trunksplitter, @barktooth])
      assert Enum.map(progress, &elem(&1, 0)) == [200, 400, 600]
    end
  end

  describe "kills needed by difficulty and count" do
    # Kills of one difficulty that complete a dynamic objective of the count in the first column,
    # with the weights of Creature2Difficulty (1 = 0.2, 2 = 0.3, 3 = 0.5, 4 = 0.8, 5 = 1.25,
    # 6 = 1.8, 12 = 9.0). Before the weighting every row was its count.
    @difficulties [1, 2, 3, 4, 5, 6, 12]
    @table %{
      3 => [5, 3, 2, 2, 1, 1, 1],
      4 => [6, 4, 3, 2, 1, 1, 1],
      5 => [7, 5, 3, 2, 2, 1, 1],
      6 => [9, 6, 4, 3, 2, 1, 1],
      8 => [11, 8, 5, 3, 2, 2, 1],
      10 => [14, 10, 6, 4, 3, 2, 1],
      12 => [17, 11, 7, 5, 3, 2, 1],
      20 => [28, 18, 11, 7, 5, 4, 1]
    }

    test "the difficulty weights are the client's" do
      weights = Enum.map(@difficulties, &BezgelorWorld.Loot.Profile.weight/1)

      for {got, want} <- Enum.zip(weights, [0.2, 0.3, 0.5, 0.8, 1.25, 1.8, 9.0]),
          do: assert_in_delta(got, want, 1.0e-6)
    end

    for {count, kills} <- @table do
      test "count #{count}: #{inspect(kills)} kills for difficulties #{inspect(@difficulties)}" do
        got =
          Enum.map(@difficulties, fn difficulty ->
            KillCredit.kills_needed(BezgelorWorld.Loot.Profile.weight(difficulty), unquote(count))
          end)

        assert got == unquote(kills)
      end
    end

    test "a difficulty 2 creature (Grunt) needs about the count: never more, at most 2 fewer up to 20" do
      for count <- 2..20 do
        kills = KillCredit.kills_needed(0.3, count)
        assert kills <= count and kills >= count - 2, "count #{count}: #{kills}"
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

    test "no target needs more than twice the objective's count in kills" do
      too_many =
        for {q, o, c, p} <- weighted(corpus()),
            kills = div(1000 + p - 1, p),
            kills > 2 * o.count,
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
