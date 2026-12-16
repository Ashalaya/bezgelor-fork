defmodule BezgelorWorld.Scripts.OpeningDoors.Elements do
  @moduledoc false

  # Build 16042. CreatureVisualEffects attaches the native effect list when
  # the viewer receives the unit, including after a reload or range change.
  # Bind the effects to private helpers so using a pod only empties it for
  # its reader. The four interactive decanters remain shared.
  @flags %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  # Exolab dressing 6, prison pods 5366..5369 in the instance spawn order.
  # FX_MISC02 sits 8.477 m up the model, scaled by 0.4 on a decanter.
  # The Earth and Fire flow actors are inferred from their charge effects.
  @pod_height -143.43 + 8.477 * 0.4
  @earth [
    {49_105, {-117.004, @pod_height, -43.465}},
    {49_105, {-117.595, @pod_height, -71.212}}
  ]
  @fire [
    {49_106, {-105.678, @pod_height, -79.853}},
    {49_106, {-105.678, @pod_height, -34.741}}
  ]

  # Water Air Effects (action set 2433) combines the twister and ice spike.
  # All four bases have caps. Place the effects just above the bases' rims.
  @water_air [
    {49_041, {105.498, -144.445, -79.678}},
    {49_041, {105.498, -144.445, -34.888}},
    {49_041, {117.430, -144.287, -43.289}},
    {49_041, {117.372, -144.293, -71.194}}
  ]

  # The two summons stand on the room floor 4 m inward from pods 5356 and
  # 5359. Their exact starting positions are inferred.
  def water_positions, do: [{105.498, -144.9, -75.678}, {105.498, -144.9, -38.888}]

  # STR_Drusera_01EndRoom_000.sector_interior.i3, map prop 3324521.
  # Centre each charge on its pedestal's 20 rim vertices at the height
  # of the outer lip. Order inferred from the footage, left to right from the bridge.
  @chamber [
    {56_291, {39.185, -761.824, 227.351}},
    {56_296, {39.907, -761.824, 260.212}},
    {56_295, {17.181, -761.824, 283.959}},
    {56_292, {-15.681, -761.824, 284.681}},
    {56_297, {-39.428, -761.824, 261.955}},
    {56_294, {-40.150, -761.824, 229.093}}
  ]

  @rooms %{earth: @earth, fire: @fire, water_air: @water_air, chamber: @chamber}

  def chamber_lights, do: @chamber

  # Each Water/Air helper starts four effects. Space out their creation
  # over the first second so they don't all arrive with the pressure meter.
  def start(guid, :water_air), do: [water_timer(guid, 0)]
  def start(guid, room), do: Enum.flat_map(Map.fetch!(@rooms, room), &spawn_light(guid, &1))

  def water_light(guid, index) do
    next = if index + 1 < length(@water_air), do: [water_timer(guid, index + 1)], else: []
    spawn_light(guid, Enum.fetch!(@water_air, index)) ++ next
  end

  defp water_timer(guid, index), do: {:timer, {:water_light, guid}, 250, index}

  def start(guid, room, position) do
    Enum.flat_map(pod(room, position), &spawn_light(guid, &1))
  end

  def spent(guid, room, position) do
    for light <- pod(room, position), do: remove(guid, light)
  end

  def stop(guid, room) do
    cancel = if room == :water_air, do: [{:cancel_timer, {:water_light, guid}}], else: []
    cancel ++ Enum.map(Map.fetch!(@rooms, room), &remove(guid, &1))
  end

  def stop(guid), do: Enum.flat_map(Map.keys(@rooms), &stop(guid, &1))

  # Compare only the floor coordinates. Each helper floats above the
  # matching decanter, whose position is rounded in the instance data.
  defp pod(room, {x, _, z}) when room in [:earth, :fire] do
    for {_, {px, _, pz}} = light <- Map.fetch!(@rooms, room),
        abs(px - x) < 0.1 and abs(pz - z) < 0.1,
        do: light
  end

  defp spawn_light(guid, {id, position} = light) do
    tag = tag(guid, light)
    who = {:spawned, tag}

    [
      {:despawn, who},
      {:spawn, id, position, tag: tag, only_for: guid, faction: 219, keep_height: true},
      {:set_flags, who, @flags},
      {:auto_attack, who, false}
    ]
  end

  defp remove(guid, light), do: {:despawn, {:spawned, tag(guid, light)}}
  defp tag(guid, {id, position}), do: {:element, guid, id, position}
end
