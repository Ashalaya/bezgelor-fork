defmodule BezgelorWorld.Script.WinterfestSkyboxAuraTest do
  @moduledoc """
  The Winterfest skybox spells, 83708 (Thayd, zone 122) and 83709 (Illium, zone 2191), through
  `/c script aura`. Their one Fluff row is gated by prerequisites 40058 and 40059: the player must be in
  the zone and Winterfest (live event 14) must be on. So the aura comes on in its own zone while Winterfest
  is on, and not in the other zone or while it is off.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Commands

  @thayd_spell 83_708
  @illium_spell 83_709
  # Anomaly Jump's aura, which gm_aura_test puts on a player in any zone. A control: the zone runs the
  # requests it is sent in order, so once this aura is on, every earlier `/c script aura` has been run.
  @control 24_881
  @thayd 122
  @illium 2191

  setup do
    before = Application.get_env(:bezgelor_world, :live_event_overrides, %{})
    on_exit(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, before) end)
    :ok
  end

  defp winterfest(mode),
    do: Application.put_env(:bezgelor_world, :live_event_overrides, %{"winterfest" => mode})

  defp aura_on?(zone, player, spell),
    do: Enum.any?(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == spell))

  # A player standing in world zone `zone_id` (the client's InSubZone, read from the character).
  defp player_in(zone_id, id) do
    zone = start_zone()
    player = enter(zone, connection(), id: id, character: [world_zone_id: zone_id])
    {zone, player}
  end

  # Asks for the spell's aura, then for the control, and waits for the control. The spell's answer is
  # settled once the control is on.
  defp ask(zone, player, spell) do
    assert Commands.run(["aura", "#{spell}"], zone, player) =~ "on you"
    assert Commands.run(["aura", "#{@control}"], zone, player) =~ "on you"

    assert eventually(fn -> aura_on?(zone, player, @control) end, 3_000),
           "the control aura did not arrive"
  end

  test "Thayd's skybox aura comes on in Thayd while Winterfest is on" do
    winterfest(:on)
    {zone, player} = player_in(@thayd, 9_301)
    ask(zone, player, @thayd_spell)
    assert aura_on?(zone, player, @thayd_spell), "the Thayd skybox aura did not arrive in Thayd"
  end

  test "Thayd's skybox aura does not come on while Winterfest is off" do
    winterfest(:off)
    {zone, player} = player_in(@thayd, 9_302)
    ask(zone, player, @thayd_spell)
    refute aura_on?(zone, player, @thayd_spell)
  end

  test "Thayd's skybox aura does not come on outside Thayd" do
    winterfest(:on)
    {zone, player} = player_in(@illium, 9_303)
    ask(zone, player, @thayd_spell)
    refute aura_on?(zone, player, @thayd_spell)
  end

  test "Illium's skybox aura comes on in Illium while Winterfest is on" do
    winterfest(:on)
    {zone, player} = player_in(@illium, 9_304)
    ask(zone, player, @illium_spell)

    assert aura_on?(zone, player, @illium_spell),
           "the Illium skybox aura did not arrive in Illium"
  end

  test "Illium's skybox aura does not come on while Winterfest is off" do
    winterfest(:off)
    {zone, player} = player_in(@illium, 9_305)
    ask(zone, player, @illium_spell)
    refute aura_on?(zone, player, @illium_spell)
  end
end
