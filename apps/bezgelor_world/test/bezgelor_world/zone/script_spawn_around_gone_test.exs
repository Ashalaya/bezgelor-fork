defmodule BezgelorWorld.Zone.ScriptSpawnAroundGoneTest.Spiller do
  @moduledoc false
  # A boss's rotation that spills adds around itself
  # (Tugga's Meat Wave: `{:spawn, 32616, {:around, :self, 12.0}, ...}`).
  use BezgelorWorld.Script, creature: [1]

  def on_signal("spill", _data, _ctx),
    do: [{:spawn, 32_616, {:around, :self, 12.0}, %{count: 3}}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.ScriptSpawnAroundGoneTest do
  @moduledoc """
  A spawn around a unit whose position cannot be found (its owner left the creature store while the script still
  runs) spawns nothing and records no error. Production saw `{cx, cy, cz} = nil` raise a MatchError from
  `ScriptHooks.spawn_positions/4` every 17 s for an hour in a Skullcano instance (#1598).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Zone.{Creatures, ScriptHooks, Scripts}
  alias BezgelorWorld.Zone.ScriptSpawnAroundGoneTest.Spiller

  @owner 5001
  @key {:creature, @owner, Spiller}

  defp scripts, do: Scripts.add(Scripts.new(), @key, :creature, Spiller, nil, @owner)

  defp zone(creatures) do
    %{
      zone_id: 1,
      instance_id: 1,
      zone_creatures: %Creatures{world_id: 1, creatures: creatures},
      player_info: %{},
      entities: %{},
      scripts: scripts()
    }
  end

  defp effect(state, _effect), do: state

  test "a spawn around an owner that is no longer on the map spawns nothing and records no error" do
    state = ScriptHooks.signal(zone(%{}), @key, "spill", %{}, &effect/2)

    assert Scripts.errors(state.scripts) == []
    assert state.zone_creatures.creatures == %{}
    refute Scripts.get(state.scripts, @key).disabled
  end

  test "a spawn around an owner on the map still spills around it" do
    pos = {100.0, 5.0, 100.0}

    owner = %{
      entity: %Entity{
        guid: @owner,
        type: :creature,
        creature_id: 1,
        name: "Boss",
        position: pos,
        health: 100,
        max_health: 100,
        level: 5
      },
      ai: %AI{state: :combat, spawn_position: pos, wander_enabled: false},
      spawn_position: pos
    }

    state = ScriptHooks.signal(zone(%{@owner => owner}), @key, "spill", %{}, &effect/2)

    assert Scripts.errors(state.scripts) == []
    spilled = for {g, c} <- state.zone_creatures.creatures, g != @owner, do: c.entity.position
    assert length(spilled) == 3

    assert Enum.all?(spilled, fn {x, _y, z} ->
             abs(:math.sqrt((x - 100.0) ** 2 + (z - 100.0) ** 2) - 12.0) < 1.0e-6
           end)
  end
end
