defmodule BezgelorWorld.Spell.AimNoteCostTest do
  @moduledoc """
  At debug level, a player's damage cast that selected no target says where the nearest unit it could have hurt
  stood. Finding that one unit must not build every unit around the caster a second time.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import BezgelorWorld.Test.CallCount

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{Caster, Unit}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  setup do
    previous = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: previous) end)
    :ok
  end

  # Warrior Kick (Spell4Base 38017): a 7-unit cone with a Damage effect.
  @kick 38017
  @pos {100.0, 0.0, 100.0}
  @yaw 1.5

  @player %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    position: @pos,
    rotation: {@yaw, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 3,
    health: 300,
    max_health: 300,
    properties: %{35 => 1_000.0}
  }

  defp behind(distance),
    do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2 + :math.pi(), distance)

  defp spawn_at(cs, distance, faction) do
    {{:ok, guid}, cs} = Creatures.spawn(cs, 2, behind(distance))

    cs =
      Creatures.update(cs, guid, fn c ->
        c = %{c | entity: %{c.entity | faction: faction}}

        Map.update(
          c,
          :spawn_def,
          nil,
          &(&1 && Map.merge(&1, %{faction1: faction, faction2: faction}))
        )
      end)

    {guid, cs}
  end

  test "the nearest hostile behind the caster is named, and only its unit is built" do
    {hostile, cs} = spawn_at(Creatures.new(1), 3.0, 171)

    cs =
      Enum.reduce(1..20, cs, fn i, cs ->
        {_guid, cs} = spawn_at(cs, 4.0 + i / 20, 171)
        cs
      end)

    world =
      %{zone_id: 1, zone_creatures: cs, player_info: %{}, entities: %{}}
      |> Instance.spell_world()
      |> Map.merge(%{random: fn _low, _high -> 9_999 end, effect_id: fn -> 1 end})

    {caster, [_, {:schedule, _delay, id} | _]} =
      Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @player, 0)

    {log, built} =
      calls({Unit, :from_creature, 1}, fn ->
        capture_log([level: :debug], fn -> Caster.execute(caster, id, @player, 0, world) end)
      end)

    assert log =~ "nearest hostile #{hostile} at 3.0 m, "
    assert built == 1
  end

  @tag timeout: 300_000
  test "nearest_where is the nearest of units_near filtered, at spots all over world 51" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(51))
    sample = cs.creatures |> Enum.sort() |> Enum.take_every(97) |> Enum.map(&elem(&1, 1))

    world =
      Instance.spell_world(%{zone_id: 51, zone_creatures: cs, player_info: %{}, entities: %{}})

    answers =
      for c <- sample, faction <- [166, 167], radius <- [3.0, 12.0] do
        {x, y, z} = c.entity.position
        at = {x + 1.0, y, z}
        accept? = &Caster.damageable?(&1, %{@player | faction: faction, position: at})

        expected =
          world.units_near.(at, radius)
          |> Enum.filter(accept?)
          |> Enum.min_by(&Telegraph.distance(at, &1.position), fn -> nil end)

        assert world.nearest_where.(at, radius, accept?) == expected
        expected
      end

    assert Enum.any?(answers, &is_map/1)
    assert Enum.any?(answers, &is_nil/1)
  end
end
