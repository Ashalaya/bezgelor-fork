defmodule BezgelorWorld.Spell.HealCountsCasterTest do
  @moduledoc """
  Heals "to yourself or an ally" count their caster among the units they choose from (Spell4TargetMechanics
  flag 0x20, `BezgelorWorld.Spell.AoeTargets.counts_caster/2`). They have rows for telegraph targets only, so a
  Medic alone was not healed by Triage (GitHub #2777), nor an Esper by Mending Banner (#1125) or Warden (#1126).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Vital}

  @triage 29_888
  @runic_healing 38_507
  @mending_banner 33_345
  @warden_heal 36_660
  # "Restore health and Pull party members": no flag 0x20.
  @extricate 42_241

  @caster 0x2000_0001
  @ally 0x2000_0002
  @pos {100.0, 0.0, 100.0}

  defp player(guid, class, position, health) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: health,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: %{}
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  # The units healed by one cast of `spell4_id` by the first of `units`, with the casts it proxies.
  defp healed(spell4_id, [caster | _] = units) do
    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {state, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false}, caster, 0)

    for {:heal, guid, n} when n > 0 <- follow(state, actions, caster, world, 0, 40),
        uniq: true,
        do: guid
  end

  defp follow(_state, [], _caster, _world, _now, _left), do: []

  defp follow(state, [{:schedule, ms, id} | rest], caster, world, now, left) when left > 0 do
    {state, more} = Caster.execute(state, id, caster, now + ms, world)

    more ++
      follow(
        state,
        rest ++ for({:schedule, _, _} = s <- more, do: s),
        caster,
        world,
        now + ms,
        left - 1
      )
  end

  defp follow(state, [_ | rest], caster, world, now, left),
    do: follow(state, rest, caster, world, now, left)

  test "Triage heals the Medic when no ally is in its area" do
    assert healed(@triage, [player(@caster, 4, @pos, 50_000)]) == [@caster]
  end

  test "Triage heals one unit: whoever is missing the most health, the Medic or the ally" do
    medic = &player(@caster, 4, @pos, &1)
    ally = &player(@ally, 4, ahead(10.0), &1)

    assert healed(@triage, [medic.(90_000), ally.(50_000)]) == [@ally]
    assert healed(@triage, [medic.(50_000), ally.(90_000)]) == [@caster]
  end

  test "Runic Healing and Mending Banner heal their caster when alone" do
    assert healed(@runic_healing, [player(@caster, 7, @pos, 50_000)]) == [@caster]
    assert healed(@mending_banner, [player(@caster, 3, @pos, 50_000)]) == [@caster]
  end

  test "which spells count their caster, and where it has to stand" do
    player = player(@caster, 4, @pos, 50_000)
    counts = fn id -> id |> spell4() |> AoeTargets.counts_caster(player) end

    assert counts.(@triage) == :always
    assert counts.(@runic_healing) == :always
    assert counts.(@mending_banner) == :always
    # The Warden's own circle: the Esper has to stand in it.
    assert counts.(@warden_heal) == :inside
    assert counts.(@extricate) == false
    # Crisis Wave, "yourself and 4 allies": the caster has a row of its own.
    assert counts.(41_382) == false
    # Atomic Surge, for foes.
    assert counts.(32_351) == false
    assert AoeTargets.counts_caster(spell4(@triage), %{player | type: :creature}) == false
  end

  test "Extricate does not heal the Medic" do
    assert healed(@extricate, [player(@caster, 4, @pos, 50_000)]) == []
  end

  defp spell4(id) do
    {:ok, spell4} = BezgelorData.Store.get(:spells, id)
    spell4
  end
end
