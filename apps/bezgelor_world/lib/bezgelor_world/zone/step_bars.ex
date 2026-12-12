defmodule BezgelorWorld.Zone.StepBars do
  @moduledoc """
  The action bar a quest step shows its player while they stand near the unit the step is about.

  Show and Tell (4766), step 1, "Use Radu's illusions on the Captured Crimson Airman" (QuestObjective 6583):
  the illusions are the four threat spells of ActionBarShortcutSet 138 (26718 to 26721). No client table
  grants that bar (no ActionBarSet effect names set 138), so the server shows it: a planned bar, sent with
  ServerShowActionBar through `BezgelorWorld.Zone.PlayerAuras.action_bar/3`, the packet an ActionBarSet
  aura sends.

  A bar is wanted while its quest's step is open (`QuestLog.objective_active?/3`) and a unit of its
  creature is within its reach. It is hidden again when the player leaves that reach, the step is done or
  the quest is no longer held. `plan/3` is checked by the zone on each move of the player and after each
  cast of theirs (`BezgelorWorld.Zone.Instance`). The zone keeps the bar it showed as `:step_bar` in the
  player's info, so a bar is only sent when it changes, and a new session starts with none.

  The reach (20 m) and the bar's slot (0) are designed, not client data (docs/design/designed-values.md,
  "Show and Tell"). Switch: `config :bezgelor_world, show_and_tell_illusions: false`.
  """

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerAuras

  @bars [
    %{
      quest: 4_766,
      index: 1,
      creature: 17_621,
      shortcut_set: 0,
      set: 138,
      reach: 20.0,
      switch: :show_and_tell_illusions
    }
  ]

  @doc """
  The bar to show for a player and the packets that change it from the one shown, as
  `{bar_or_nil, outbound}`. `near?.(creature_id, reach)` says whether a live unit of the creature is
  within `reach` of the player.
  """
  @spec plan(non_neg_integer(), map(), (non_neg_integer(), float() -> boolean())) ::
          {map() | nil, [{:to_player, atom(), binary()}]}
  def plan(guid, info, near?) do
    log = Map.get(info, :quests) || QuestLog.new()
    want = Enum.find(@bars, &wanted?(&1, log, near?))
    have = Map.get(info, :step_bar)

    if want == have do
      {have, []}
    else
      hide = if have, do: [PlayerAuras.action_bar(guid, have.shortcut_set, 0)], else: []
      show = if want, do: [PlayerAuras.action_bar(guid, want.shortcut_set, want.set)], else: []
      {want, hide ++ show}
    end
  end

  defp wanted?(bar, log, near?) do
    switch_on?(bar) and QuestLog.objective_active?(log, bar.quest, bar.index) and
      near?.(bar.creature, bar.reach)
  end

  defp switch_on?(%{switch: key}), do: Application.get_env(:bezgelor_world, key, true) == true
end
