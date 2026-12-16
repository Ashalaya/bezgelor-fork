defmodule BezgelorWorld.Quest.PrimalLifeEnergy do
  @moduledoc """
  The Primal Life Energy of "Sylvan Test of Heart" (Quest2 7025, Celestion, GitHub #1092): collect the
  energy Yaenna summons and carry it to the Elder Wisdom Tree's roots.

  The data names the steps and the things, not how they meet:

    * 12888 "Jump through Primal Life Energy to collect it" (ActivateEntity, count 1) names no unit; its
      marker is WorldLocation2 25910 (10 m) by the tree.
    * 12891 "Deliver Primal Life Energy to the Elder Wisdom Tree's Roots" (count 10), at the two root
      markers 25522 and 25523; the hidden tallies 12833 and 12834 go with it
      (`ObjectiveRules.delivery_tally?/1`).
    * Creature2 33564 "Q7025 Primal Life Anomaly" (and 51857, a Greater one) and Spell4 36774 "Q7025 Primal
      Life Energy" (15 s) exist, but no capture places the anomaly and nothing in the data casts the spell:
      retail's server script did both.

  **Invented by owner decision, needs confirmation** (docs/design/designed-values.md, Quests; Status: guess):
  four anomalies stand by the tree (`designed_scenery.json`). Moving through one (the pass-through column of
  `BezgelorWorld.Zone.PassThrough`, every time, as it is never spent) puts 36774 on the player, unless
  they hold it already (its 15 s are not renewed), and does 12888. Standing at a root marker while holding 36774 delivers it: one delivery of 12891, and the energy is
  gone. Without it the roots count nothing, so the two steps no longer complete by walking to their markers
  (`objective?/1`, left out of `ObjectiveRules.location_objective?/1`). A root takes the energy within 5 m
  of its marker, not the 15 m a map marker is widened to (`ObjectiveRules.at_location?/3`): two of the
  anomalies stand 12 and 14 m from the first root, so the energy would be delivered as it is collected. The
  count and spots of the anomalies, the 5 m, that one energy is one delivery, and that the Greater anomaly is not used are guesses.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Spell.Auras

  @quest 7_025
  @collect 12_888
  @deliver 12_891
  @anomaly 33_564
  @energy 36_774
  # How near a root marker the energy is delivered (sideways, and above or below), m. Designed.
  @root_radius 5.0
  @root_height 8.0

  @doc "The quest."
  def quest_id, do: @quest

  @doc "The Primal Life Anomaly a player moves through to collect the energy."
  def anomaly, do: @anomaly

  @doc "The energy the player carries (Spell4 36774, 15 s)."
  def energy, do: @energy

  @doc "Is `creature_id` the anomaly?"
  def anomaly?(creature_id), do: creature_id == @anomaly

  @doc "Is `objective_id` one of the two steps done here rather than at their markers?"
  def objective?(objective_id), do: objective_id in [@collect, @deliver]

  @doc "Does the player's quest log still want energy: the quest Accepted and the delivery not done?"
  @spec wanted?(QuestLog.t() | nil) :: boolean()
  def wanted?(%QuestLog{quests: quests}) do
    with %{state: state, objectives: progress} <- Map.get(quests, @quest),
         true <- state == QuestLog.state(:accepted),
         {:ok, info} <- Info.get(@quest),
         index when is_integer(index) <- Enum.find_index(info.objectives, &(&1.id == @deliver)) do
      Enum.at(progress, index, 0) < Enum.at(info.objectives, index).count
    else
      _ -> false
    end
  end

  def wanted?(_log), do: false

  @doc "Does the player hold the energy?"
  @spec carrying?(map()) :: boolean()
  def carrying?(info), do: @energy in Auras.spell_ids(Map.get(info, :auras) || %{})

  @doc "Is `position` in world `world_id` at one of the roots (a marker of the delivery)?"
  @spec at_roots?(non_neg_integer(), {float(), float(), float()}) :: boolean()
  def at_roots?(world_id, {x, y, z}) do
    with {:ok, info} <- Info.get(@quest),
         %{locations: locations} <- Enum.find(info.objectives, &(&1.id == @deliver)) do
      Enum.any?(locations, fn id ->
        case Store.get_world_location(id) do
          {:ok, %{worldId: ^world_id} = l} ->
            dx = x - l.position0
            dz = z - l.position2

            dx * dx + dz * dz <= @root_radius * @root_radius and
              abs(y - l.position1) <= @root_height

          _ ->
            false
        end
      end)
    else
      _ -> false
    end
  end

  @doc "The quest log with the collection step done (`QuestLog.objective_update_matching/3`)."
  def collect(log), do: QuestLog.objective_update_matching(log, &step?(&1, &2, @collect), 1)

  @doc "The quest log with one delivery made."
  def deliver(log), do: QuestLog.objective_update_matching(log, &step?(&1, &2, @deliver), 1)

  defp step?(quest_id, objective, id), do: quest_id == @quest and objective.id == id
end
