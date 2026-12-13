defmodule BezgelorWorld.Scripts.CelestialLily do
  @moduledoc """
  The Celestial Lilies of Celestion (Creature2 34558, "Celestial Lily - A2366 - Celestion T2 - JGP";
  five captured spawns in world 51, in the forests around Sylvan Glade): the find of achievement 2366
  "Celestial Tender" ("Find and gather a Celestial Lily from the forests around Sylvan Glade",
  Achievement type 12, `value` 1). GitHub #1862: the lily is drawn usable and nothing came of using it.

  What the client tables give: the lily has no activate spell, a 2 s activation (`activateSpellCastTime`
  2000, `activateSpellMaxRange` 3) and an interact context (`genericStringGroupsIdInteractContext` 26).
  Its visibility and animation prerequisite 13029 is "achievement 2366 not completed" (type 7, compared
  NotEqual) with the player's faction (type 250, 167): the client shows the lily until the achievement
  is held, so its use is what awards 2366. Achievement type 12 is a scripted counter, completed by no
  event of the stream (`BezgelorData.AchievementTypes`), so the award is this script's.

  A use: F "Collect" in the real client sends ClientLootItem naming the lily (no activation packet; seen
  in a client run on the PR, see `Zone.Instance`'s loot handling), and either activation packet is taken
  too. Each gives 2366 for the player (once; `{:award, ...}` leaves a completed one
  as it is), and the lily leaves that player's view. Logs `[CelestialLily]`.
  """
  use BezgelorWorld.Script, creature: [34_558]

  require Logger

  @lily 34_558
  @achievement 2366

  @doc "The lily's Creature2 id."
  def lily, do: @lily

  @doc "The achievement its use awards: 2366 \"Celestial Tender\"."
  def achievement, do: @achievement

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @lily}, kind, _ctx) when kind != :scan do
    Logger.debug("[CelestialLily] #{player} gathered a Celestial Lily")
    [{:award, player, @achievement}, {:hide_from, player, :self}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
