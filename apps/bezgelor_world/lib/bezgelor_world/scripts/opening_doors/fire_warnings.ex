defmodule BezgelorWorld.Scripts.OpeningDoors.FireWarnings do
  @moduledoc false

  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Script.Context

  # The escape is longer than the client's view range. A private fire has only
  # its owner's connection as a viewer. Start its warning after creation and
  # retire it on leaving view, so backtracking can show the same fire again.
  def sync(ctx, players, previous) do
    visible =
      for guid <- players,
          unit <- Context.spawned(ctx, {:lab_fires, guid}),
          CreatureViewers.viewers(unit) != [],
          into: %{},
          do: {unit, guid}

    {kept, ended} = Map.split_with(previous, fn {unit, _} -> Map.has_key?(visible, unit) end)

    Enum.reduce(visible, {finish(ended), kept}, fn {unit, guid}, {actions, casts} ->
      with false <- Map.has_key?(casts, unit),
           %{alive?: true, position: at} <- Context.creature(ctx, unit) do
        id = rem(System.unique_integer([:positive, :monotonic]) - 1, 0xFFFFFFFF) + 1
        {start(guid, unit, id, at) ++ actions, Map.put(casts, unit, {guid, id})}
      else
        _ -> {actions, casts}
      end
    end)
  end

  def leave(casts, guid) do
    {ended, kept} = Map.split_with(casts, fn {_, {owner, _}} -> owner == guid end)
    {finish(ended), kept}
  end

  # Spell4Telegraph 21134 draws 9331, the same 5 m circle used for contact.
  # Send only the visual cast. Executing 47111 would add indefinite area damage
  # on top of the shared burn cooldown in Hazards.
  defp start(guid, unit, id, at) do
    circle = [%{telegraph_id: 9331, attached_unit_id: unit, position: at, yaw: 0.0}]

    [
      {:packet, guid,
       %World.ServerSpellStart{
         server_unique_id: id,
         spell4_id: 47_111,
         caster_id: unit,
         primary_target_id: unit,
         field_position: at,
         initial_positions: [%{unit_id: unit, position: at, yaw: 0.0}],
         telegraph_positions: circle,
         user_initiated_spell_cast: false
       }},
      {:packet, guid,
       %World.ServerSpellGo{
         server_unique_id: id,
         primary_destination: at,
         telegraph_positions: circle
       }}
    ]
  end

  # As in Zone.CombatHooks, Finish alone leaves the telegraph on the floor.
  defp finish(casts) do
    Enum.flat_map(casts, fn {_, {guid, id}} ->
      [
        {:packet, guid,
         %World.ServerSpellInterrupted1{
           server_unique_id: id,
           cast_result: 0x22,
           cancel_cast: true
         }},
        {:packet, guid, %World.ServerSpellFinish{server_unique_id: id}}
      ]
    end)
  end
end
