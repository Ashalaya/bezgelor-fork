defmodule BezgelorWorld.Zone.SpellStateTest.Bleeder do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, position, _ctx),
    do: [{:spawn, 5_468, position, tag: :bleeder, level: 5, faction: 691}]

  def on_signal(:bleed, {creature, spell, player}, _ctx), do: [{:cast, creature, spell, player}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.SpellStateTest do
  @moduledoc """
  `Zone.Instance.spell_state/2`, what the admin page's Spells tab shows of an online player. The player's zone
  answers it, so a player's effects must never stop it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.SpellStateTest.Bleeder

  @at {4157.45, -744.21, -5536.05}
  # Damage over time on its target (Spell4 2257: 8 s, a tick every 2 s)
  @bleed 2_257

  test "a player under damage over time is listed with it, and the zone goes on" do
    zone = start_zone(scripts: [{:map, :all, Bleeder, nil}])
    pid = zone_pid(zone)
    {x, y, z} = @at
    player = enter(zone, connection(), position: @at, id: 9_118)

    Instance.scripts(zone, {:signal_maps, :spawn, {x + 2.0, y, z}})

    creature =
      eventually(
        fn -> with [c | _] <- creatures_of(zone, 5_468, @at, 10.0), do: c.entity.guid end,
        3_000
      )

    assert creature

    Instance.scripts(zone, {:signal_maps, :bleed, {creature, @bleed, player}})

    assert eventually(fn -> bleeding?(zone, player) end, 5_000),
           "the damage over time did not land"

    assert %{auras: auras} = Instance.spell_state(zone, player)
    assert %{periodic: :damage} = Enum.find(auras, &(&1.spell4_id == @bleed))
    assert zone_pid(zone) == pid
  end

  # Read without `spell_state/2`, which this is about.
  defp bleeding?(zone, player) do
    # The player's entry has no `:auras` key until its first effect lands.
    auras = Map.get(:sys.get_state(zone_pid(zone)).player_info[player], :auras, %{})
    Enum.any?(Map.values(auras), &(&1.spell4_id == @bleed))
  end

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))
end
