defmodule BezgelorWorld.Spell.HeldAreaProxyTest do
  @moduledoc """
  An endless spell's periodic Proxy row aimed at the units in its telegraphs (Wrathbone's Magma Shard circle 77004,
  row 199992: tickTime 500, flag 0x2, targetFlags 4, dataBits01 Magma Shard 77006) proxies its spell once at each unit
  the execution found, and leaves no aura on them: an aura ticked Magma Shard on whoever the circle had touched once,
  however far they ran (playtest, 2026-12-09). A script holds the spell on with `repeat_ms` for the ticks.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  @circle %{id: 77_004, duration: 0xFFFF_FFFF}
  @row %{
    id: 199_992,
    spellId: 77_004,
    targetFlags: 4,
    effectType: 26,
    tickTime: 500,
    flags: 2,
    dataBits01: 77_006,
    dataBits03: 1_065_353_216,
    dataBits04: 0xFFFF_FFFF,
    dataBits05: 60
  }

  defp unit(guid, type),
    do: %{
      guid: guid,
      type: type,
      faction: 1230,
      level: 10,
      health: 4500,
      max_health: 4500,
      alive?: true,
      position: {0.0, 0.0, 0.0},
      auras: []
    }

  defp run(row, spell4, params \\ %{held: true}) do
    targets = [
      %{flags: 0x01, unit: unit(1, :creature), effects: []},
      %{flags: 0x04, unit: unit(2, :player), effects: []},
      %{flags: 0x04, unit: unit(3, :player), effects: []}
    ]

    Caster.run_effect(row, spell4, unit(1, :creature), {targets, [], []}, %{effect_id: fn -> 1 end}, params)
  end

  test "each unit in the circle gets Magma Shard once, and no aura" do
    {_targets, actions, proxies} = run(@row, @circle)

    refute Enum.any?(actions, &match?({:apply_aura, _, _}, &1))
    assert Enum.sort(for p <- proxies, do: {p.spell4_id, p.target_id}) == [{77_006, 2}, {77_006, 3}]
  end

  test "a cast nobody holds on keeps the row as it was (Skullcano's Molten Torrent and other content)" do
    {_targets, _actions, proxies} = run(@row, @circle, %{})

    refute Enum.sort(for p <- proxies, do: {p.spell4_id, p.target_id}) == [{77_006, 2}, {77_006, 3}]
  end
end
