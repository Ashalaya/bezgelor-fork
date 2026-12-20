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

  ## The portals

  The hall's portal (71132) and the bridge's three large portals (71221) are destroyed
  by killing the Tethered Organisms round them (retail footage: "Kill the Tethered
  Organisms to destroy the portal", the bridge's bar counts portals: 33%, 66%, done).
  The organisms (71133, veteran 71135) are spawns of the instance document; each is
  linked to the nearest portal when it comes into the zone and holds a beam to it
  (Spell4 81640, "Etheric Beam - Being to Portal"). When the last organism of a portal
  is gone, killed or taken out of the zone any other way, the portal dies, which is
  the kill the objectives (4921, 4923) wait for: a portal cannot stay standing for good
  with nothing left to kill. The portal itself cannot be targeted (designed).
  """
  use BezgelorWorld.Script, map: 3404

  alias BezgelorWorld.Script.Context

  @public_event 781
  @dont_get_hit 4942
  # Etheric Burst (Spell4 81986) and its veteran version (82773): the portal's burst, cast by the portal on itself.
  @etheric_burst [81_986, 82_773]
  @organisms [71_133, 71_135]
  @portals [71_132, 71_221]
  # Etheric Beam - Being to Portal: the tether between an organism and its portal (a channel of one second).
  @beam 81_640

  @doc "The expedition's public event."
  def public_event, do: @public_event

  @impl true
  def on_load(ctx) do
    instance = BezgelorWorld.Script.Context.instance(ctx)

    {[{:public_event, :start, @public_event}, {:log, :info, "Evil from the Ether started (#{inspect(instance && instance.owner)})"}],
     %{bridge: false, links: %{}}}
  end

  # A Tethered Organism comes into the zone: it is tied to the nearest portal and holds a beam to it. A portal
  # comes into the zone: it cannot be targeted.
  @impl true
  def on_add_to_map(%{type: :creature, creature_id: id, guid: guid, position: position}, ctx) when id in @organisms do
    case nearest_portal(ctx, position) do
      nil ->
        :ok

      portal ->
        links = Map.put(links(ctx), guid, portal.guid)
        {[{:cast, guid, @beam, portal.guid, %{repeat_ms: 1_000}}], Map.put(state(ctx) || %{}, :links, links)}
    end
  end

  def on_add_to_map(%{type: :creature, creature_id: id, guid: guid}, _ctx) when id in @portals,
    do: [{:set_flags, guid, %{untargetable: true}}]

  def on_add_to_map(_entity, _ctx), do: :ok

  # An organism that leaves the zone without being killed (despawned) counts as gone: its portal must not stay up.
  @impl true
  def on_remove_from_map(%{type: :creature, creature_id: id, guid: guid}, ctx) when id in @organisms,
    do: organism_gone(guid, ctx)

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_signal(:bridge, _data, ctx), do: {[], Map.put(state(ctx) || %{}, :bridge, true)}
  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@public_event, result, _ctx),
    do: [{:match, :finish, if(result == :success, do: :success, else: :failure)}]

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, creature_id: id, guid: guid}, _killer, ctx) when id in @organisms,
    do: organism_gone(guid, ctx)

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

  defp links(ctx), do: (state(ctx) || %{})[:links] || %{}

  # The nearest standing portal to a position (the organisms are placed round their portal).
  defp nearest_portal(ctx, position) do
    @portals
    |> Enum.flat_map(&Context.creatures(ctx, &1))
    |> Enum.min_by(&Context.distance(&1.position, position), fn -> nil end)
  end

  # One organism is gone (killed or removed): when it was the last of its portal's, the portal dies.
  defp organism_gone(guid, ctx) do
    case Map.pop(links(ctx), guid) do
      {nil, _links} ->
        :ok

      {portal, links} ->
        state = Map.put(state(ctx) || %{}, :links, links)
        standing? = Enum.any?(links, fn {organism, p} -> p == portal and alive?(ctx, organism) end)
        if standing?, do: {[], state}, else: {[{:kill, portal}], state}
    end
  end

  defp alive?(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{alive?: alive?} -> alive?
      nil -> false
    end
  end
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
  def on_public_event_phase(phase, ctx), do: Expedition.phase_actions(@world, phase, difficulty(ctx)) ++ special(phase)

  # Prime (veteran) runs: the instance's difficulty 1 (the veteran Creature2 rows where the document has them).
  defp difficulty(ctx) do
    instance = BezgelorWorld.Script.Context.instance(ctx)
    if ((instance && instance[:difficulty]) || 0) == 1, do: :veteran, else: :normal
  end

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
