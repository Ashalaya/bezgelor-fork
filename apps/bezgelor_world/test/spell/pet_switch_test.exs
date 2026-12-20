defmodule BezgelorWorld.Spell.PetSwitchTest do
  @moduledoc """
  An Engineer bot's summon button becomes the bot's ability while the bot is out
  (Spell4.spell4IdPetSwitch): Artillerybot (27002, tier 1 42814) becomes Barrage (51365),
  Bruiserbot (27082, tier 1 42894) becomes Blitz (35501). The client swaps the button itself
  when a pet of its own summoned by that Spell4 is out (ServerPetSpawned's summoning spell,
  0x1405a4b80 and the cast at 0x140564600 call 0x1403a8000, then take the row's pet switch),
  but its ClientCastSpell names only the Ability slot (the Spell4Base), so the server has to
  make the same swap. It cast the summon again instead, and the bot was replaced.
  """
  use BezgelorWorld.ScriptCase, async: false

  @artillerybot 27_002
  @barrage 51_365
  @bruiserbot 27_082
  @blitz 35_501
  @summon_cooldown_ms 1_100

  defp pets({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    state.player_info[guid] |> Map.get(:pets, %{}) |> Map.keys() |> Enum.sort()
  end

  defp press(zone, guid, base, n),
    do:
      Instance.cast_spell(zone, guid, %{spell4_base_id: base, target_id: guid, client_cast_id: n})

  for {name, base, switch} <- [
        {"Artillerybot", @artillerybot, @barrage},
        {"Bruiserbot", @bruiserbot, @blitz}
      ] do
    test "with its bot out, the #{name} button casts the bot's ability and keeps the bot" do
      zone = start_zone()

      guid =
        enter(zone, connection(), position: {0.0, 0.0, 0.0}, character: [class: 2, level: 10])

      press(zone, guid, unquote(base), 1)
      assert eventually(fn -> pets(zone, guid) != [] end, 3_000)
      bots = pets(zone, guid)

      # The summon and the bot's ability share a cooldown group (Spell4Aura spellCoolDownId00: 206
      # for Artillerybot and Barrage, 207 for Bruiserbot and Blitz); the summon starts it for its
      # 1 s (sharedCooldownUsesReduction), and a press before it ends is refused (CastResult 0xF).
      Process.sleep(@summon_cooldown_ms)
      press(zone, guid, unquote(base), 2)
      await_spell_start(unquote(switch))
      assert pets(zone, guid) == bots
    end
  end

  test "without a bot, the button summons it" do
    zone = start_zone()
    guid = enter(zone, connection(), position: {0.0, 0.0, 0.0}, character: [class: 2, level: 10])

    press(zone, guid, @artillerybot, 1)
    await_spell_start(42_814)
    assert eventually(fn -> pets(zone, guid) != [] end, 3_000)
  end
end
