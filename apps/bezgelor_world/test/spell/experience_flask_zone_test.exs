defmodule BezgelorWorld.Spell.ExperienceFlaskZoneTest do
  @moduledoc """
  The store's experience flasks through the path a game client takes (GitHub #2259): ClientItemUse
  bytes into `ItemUseHandler`, the cast run by a real zone instance, then experience earned there.

    * Flask of Advancement (6H) (Item2 74936, Spell4 81728): RewardPropertyModifier +0.5 experience
      for 6 hours ("Increases experience gains by 50% for 6 hours of game time").
    * Flask of R&R (Item2 80885, Spell4 82271): ModifyRestedXP 5.0 ("Fills your rest xp bar, up to
      your maximum amount of available rest experience for your current level").
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{PacketReader, PacketWriter, RestedXp}
  alias BezgelorWorld.{CreatureManager, KillExperience}
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @advancement 74_936
  @advancement_effect 214_995
  @six_hours 21_600_000
  @rest_flask 80_885
  @primal_elixir 44_387

  @snowstalker 11_441
  @level 32
  # XpPerLevel 32.
  @level_start 2_999_270
  @position {1000.0, 10.0, 1000.0}

  @reason_kill 2
  @reason_quest 3

  setup do
    {_account, character} = account_with_character()

    for {item_id, slot} <- [{@advancement, 0}, {@rest_flask, 1}, {@primal_elixir, 2}] do
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: item_id,
        container_type: :bag,
        bag_index: 0,
        slot: slot,
        quantity: 2,
        max_stack: 99
      })
      |> Repo.insert!()
    end

    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: @level,
      position: @position,
      health: 10_000,
      max_health: 10_000
    }

    record =
      Map.merge(character, %{
        appearance: nil,
        level: @level,
        total_xp: @level_start,
        rest_bonus_xp: 0
      })

    :ok = Instance.enter({world_id, 1}, player, record, connection())

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: guid
      }
    }

    {:ok, state: state, zone: {world_id, 1}, guid: guid, character: character}
  end

  test "a six hour Flask of Advancement is shown for 6 hours and raises kill and quest experience by half",
       ctx do
    plain = KillExperience.for_kill(@snowstalker, @level, @level)
    kill(ctx)
    assert %{total: ^plain, rest: 0, reason: @reason_kill} = experience()

    use_item(ctx.state, 0)
    assert shown?(ctx.guid, {@advancement_effect, @six_hours})
    assert wait_until(fn -> quantity(ctx.character.id, @advancement) == 1 end)

    boosted = round(plain * 1.5)
    kill(ctx)
    assert %{total: ^boosted, rest: 0, reason: @reason_kill} = experience()

    Instance.grant_xp(ctx.zone, ctx.guid, 1000, @reason_quest)
    assert %{total: 1500, rest: 0, reason: @reason_quest} = experience()
  end

  test "a Flask of R&R fills the rest pool, tells the client, and kills and quests draw on it",
       ctx do
    cap = RestedXp.cap(@level)
    use_item(ctx.state, 1)

    # The client takes rest_xp_amount off its rest pool (ServerExperienceGained.rest_gained/1).
    assert %{total: 0, rest: -cap, reason: 0} == experience()
    assert rest_pool(ctx) == cap
    assert wait_until(fn -> quantity(ctx.character.id, @rest_flask) == 1 end)

    plain = KillExperience.for_kill(@snowstalker, @level, @level)
    rest = trunc(plain * 0.5)
    total = plain + rest
    kill(ctx)
    assert %{total: ^total, rest: ^rest, reason: @reason_kill} = experience()

    Instance.grant_xp(ctx.zone, ctx.guid, 1000, @reason_quest)
    assert %{total: 1500, rest: 500, reason: @reason_quest} = experience()
    assert rest_pool(ctx) == cap - rest - 500
  end

  test "a Primal Elixir gives its level and a half of rest experience", ctx do
    cap = RestedXp.cap(@level)
    use_item(ctx.state, 2)
    assert %{total: 0, rest: -cap, reason: 0} == experience()
    assert rest_pool(ctx) == cap
  end

  # ClientItemUse: CastingId, Location, TargetUnitId, TargetLocation, Position.
  defp use_item(state, slot) do
    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(77 + slot)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    assert {:ok, _state} = ItemUseHandler.handle(packet, state)
  end

  # A creature of the player's level, out of aggro range, dies to the player.
  defp kill(%{zone: {world_id, _} = zone, guid: player}) do
    position = {1060.0, 10.0, 1000.0}
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: @snowstalker, level: @level},
            ai: AI.new(position, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    {:ok, :killed, _} = CreatureManager.damage_creature(world_id, guid, player, 100_000_000)
  end

  defp experience do
    assert_receive {:sent, :server_experience_gained, data}, 5_000

    <<total::little-32, rest::little-signed-32, 0::little-32, reason::little-32, _::binary>> =
      data

    %{total: total, rest: rest, reason: reason}
  end

  defp rest_pool(%{zone: {world_id, instance_id}, guid: guid}) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
    state.player_info[guid].character.rest_bonus_xp
  end

  defp quantity(character_id, item_id),
    do: Repo.get_by!(InventoryItem, character_id: character_id, item_id: item_id).quantity

  defp wait_until(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100) && wait_until(fun, tries - 1)
    end
  end

  # Does a ServerSpellGo list `effect` ({spell4_effect_id, time_remaining}) for `unit`? (World entry
  # casts the class's passives first.)
  defp shown?(unit, effect) do
    assert_receive {:sent, :server_spell_go, data}, 5_000
    effect in effects(data, unit) or shown?(unit, effect)
  end

  defp effects(data, unit) do
    r = PacketReader.new(data)
    {_cast_ignore_destination, r} = bits(r, 32 + 1 + 96)
    {count, r} = bits(r, 8)

    {targets, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {target, r} = bits(r, 32)
        {_ndx_flags_count_result, r} = bits(r, 8 + 8 + 16 + 4)
        {effects, r} = bits(r, 8)

        {effects, r} =
          Enum.map_reduce(List.duplicate(nil, effects), r, fn _, r ->
            {effect_id, r} = bits(r, 19)
            {_unique_and_delay, r} = bits(r, 64)
            {remaining, r} = bits(r, 32)
            {info_type, r} = bits(r, 2)
            {_, r} = if info_type == 1, do: bits(r, 7 * 32 + 16), else: bits(r, 1)
            {{effect_id, remaining}, r}
          end)

        {{target, effects}, r}
      end)

    for {^unit, effects} <- targets, effect <- effects, do: effect
  end

  defp bits(reader, n) do
    {:ok, value, reader} = PacketReader.read_bits(reader, n)
    {value, reader}
  end

  # Forwards every packet the zone sends the player to the test.
  defp connection do
    test = self()
    spawn_link(fn -> forward(test) end)
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
      _other -> :ok
    end

    forward(test)
  end
end
