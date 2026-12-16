defmodule BezgelorWorld.Scripts.EvilFromTheEther do
  @moduledoc """
  Evil from the Ether (world 3404, an expedition): NexusForever
  `EvilFromTheEtherMapScript`, an `EventBaseContentMapScript` whose OnLoad
  creates public event 781, with the rest of its gameplay as designed in
  `docs/research/2026-10-11-matching.md`.

  Runs once per instance of the expedition (instanced maps, F4): each match's
  instance has its own event. The event (`public_event_definitions.json`,
  entry 781) takes every player of the instance as a member, runs its 24
  objectives in order and begins the capture's phases as it goes
  (`Scripts.EvilFromTheEther.Event` spawns each phase's creatures). When it
  finishes, the group finder is told (`{:match, :finish, result}`): members get
  MatchFinished, the instance closes after the match's close timer.

  The "don't get hit" medal (objective 4942) is lost when a player is hit by one of
  Katja Zarkhov's exploding portals (Etheric Burst, 81986, and its veteran 82773) once
  the Shade's bridge phase has begun. A player who dies after the bridge has begun
  loses it too: a death is a hit by something, and the portal is not the only
  damage on the bridge.
  """
  use BezgelorWorld.Script, map: 3404

  alias BezgelorWorld.Script.Context

  @public_event 781
  @dont_get_hit 4942
  # Etheric Burst (Spell4 81986) and its veteran version (82773): the portal's burst, cast by the portal on itself.
  @etheric_burst [81_986, 82_773]

  @doc "The expedition's public event."
  def public_event, do: @public_event

  @impl true
  def on_load(ctx) do
    instance = BezgelorWorld.Script.Context.instance(ctx)

    {[{:public_event, :start, @public_event}, {:log, :info, "Evil from the Ether started (#{inspect(instance && instance.owner)})"}],
     %{bridge: false}}
  end

  @impl true
  def on_signal(:bridge, _data, ctx), do: {[], Map.put(state(ctx) || %{}, :bridge, true)}
  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@public_event, result, _ctx),
    do: [{:match, :finish, if(result == :success, do: :success, else: :failure)}]

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx) do
    if (state(ctx) || %{})[:bridge], do: [{:public_event, :fail, @public_event, @dont_get_hit}], else: :ok
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) when spell4_id in @etheric_burst do
    hit_a_player? = Enum.any?(hit, &(Context.player(ctx, &1) != nil))

    if hit_a_player? and (state(ctx) || %{})[:bridge],
      do: [{:public_event, :fail, @public_event, @dont_get_hit}],
      else: :ok
  end

  def on_creature_spell(_caster, _spell4_id, _hit, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.EvilFromTheEther.Event do
  @moduledoc """
  Evil from the Ether's public event 781: brings each phase's creatures in
  (`BezgelorWorld.Scripts.Expedition.phase_actions/2`) and does what the
  retail teleporters did: phase 16 takes the group up to the Shade's upper
  deck (WorldLocation2 50343), phase 18 (the bridge) arms the map script's
  "don't get hit" medal, phase 23 drops the drive schematics where Katja fell,
  phase 25 returns the group to Captain Weir's ship (the expedition's start,
  WorldLocation2 50210) for the final talk. Phase 2 (the group has gathered at
  the Skyrunner's airlock) takes it into the Shade's Medical Bay
  (WorldLocation2 50688), where the Medbay Door objective is: no walk leads
  there from the airlock (designed, issue 1575).
  """
  use BezgelorWorld.Script, public_event: 781

  alias BezgelorWorld.Scripts.Expedition

  @world 3404
  # Inside the Medical Bay's north-west door, facing into the room (designed: docs/design/designed-values.md).
  # The way on from the airlock reaches the Shade at its Crew Quarters, behind doors of later phases (issue 1575).
  @medical_bay 50688
  @upper_deck 50343
  @start 50210
  @katja 71037
  @schematics 71821

  @impl true
  def on_public_event_phase(phase, _ctx), do: Expedition.phase_actions(@world, phase) ++ special(phase)

  defp special(2), do: [{:teleport, :players, {:world_location, @medical_bay}}]
  defp special(16), do: [{:teleport, :players, {:world_location, @upper_deck}}]
  defp special(18), do: [{:signal, :map, :bridge, nil}]

  defp special(23) do
    case Expedition.position_of(@world, 22, @katja) do
      nil -> []
      position -> [{:spawn, @schematics, position, %{tag: :schematics}}]
    end
  end

  defp special(25), do: [{:teleport, :players, {:world_location, @start}}]
  defp special(_), do: []
end
