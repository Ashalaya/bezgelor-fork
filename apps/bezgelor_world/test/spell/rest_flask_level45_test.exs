defmodule BezgelorWorld.Spell.RestFlaskLevel45Test do
  @moduledoc """
  GitHub #2556 (player report 3085): a level-45 Medic in Illium used a Flask of R&R and its rested
  experience ("Rest XP") bar did not move.

  The item is Item2 80885 (and its second copy 84959), whose ItemSpecial 9243 casts Spell4 82271,
  whose one Spell4Effects row is effect type 134 ModifyRestedXP with dataBits00 5.0. The tooltip
  (en-US text 700161/719977) says it fills the Rest XP bar "up to the maximum amount of available
  Rest XP for your current level", and the client's own handler (0x1403c8760) takes a negative
  `rest_xp_amount` of `ServerExperienceGained` off its pool, so a pool that grew is sent as one.

  The pool's maximum is our designed 1.5 levels (`BezgelorProtocol.RestedXp.cap/1`,
  docs/design/designed-values.md): the flask's 5.0 levels pass it, so an empty pool at level 45
  becomes the cap, 2,684,175 (1.5 x the level's 1,789,450 XpPerLevel span), and a kill and a quest
  draw their 50% rest bonus from it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{PacketWriter, RestedXp}
  alias BezgelorWorld.{CreatureManager, KillExperience}
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # Flask of R&R (Item2 80885, ItemSpecial 9243, Spell4 82271, ModifyRestedXP 5.0).
  @rest_flask 80_885
  # Illium, the Dominion capital: where the report's character stood.
  @illium 2191
  @level 45
  # XpPerLevel 45's MinXpForLevel; 46's is 17,487,670, a span of 1,789,450.
  @level_start 15_698_220

  @snowstalker 11_441
  @position {1000.0, 10.0, 1000.0}
  @reason_kill 2
  @reason_quest 3

  setup do
    # A level-45 Dominion Medic, as in the report.
    {_account, character} = account_with_character(%{race: 1, faction_id: 166, class: 4})

    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: character.id,
      item_id: @rest_flask,
      container_type: :bag,
      bag_index: 0,
      slot: 1,
      quantity: 2,
      max_stack: 99
    })
    |> Repo.insert!()

    {:ok, _} = InstanceSupervisor.start_instance(@illium, 1, %{id: @illium, name: "Illium"})
    on_exit(fn -> InstanceSupervisor.stop_instance(@illium, 1) end)

    guid = EntityId.player(character.id)
    zone = {@illium, 1}

    record =
      Map.merge(character, %{
        appearance: nil,
        level: @level,
        total_xp: @level_start,
        rest_bonus_xp: 0
      })

    enter(zone, guid, record, @level)

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: @illium,
        instance_id: 1,
        entity_guid: guid
      }
    }

    {:ok, state: state, zone: zone, guid: guid, character: character}
  end

  test "a level-45 Flask of R&R fills the rest pool to its maximum, tells the client, and XP draws on it",
       ctx do
    cap = RestedXp.cap(@level)
    assert cap == 2_684_175

    use_item(ctx.state, 1, ctx.guid)

    # The client subtracts rest_xp_amount from its own pool: a negative one adds to it.
    assert %{total: 0, rest: -cap, reason: 0} == experience()
    assert rest_pool(ctx) == cap
    assert wait_until(fn -> quantity(ctx.character.id, @rest_flask) == 1 end)

    # A kill and a quest take their 50% rest bonus from the pool.
    plain = KillExperience.for_kill(@snowstalker, @level, @level)
    rest = trunc(plain * 0.5)
    total = plain + rest
    kill(ctx)
    assert %{total: ^total, rest: ^rest, reason: @reason_kill} = experience()

    Instance.grant_xp(ctx.zone, ctx.guid, 1000, @reason_quest)
    assert %{total: 1500, rest: 500, reason: @reason_quest} == experience()
    assert rest_pool(ctx) == cap - rest - 500
  end

  test "a character whose rest pool is already full is not filled again and keeps its pool",
       ctx do
    cap = RestedXp.cap(@level)
    set_pool(ctx, cap)
    refute_received {:sent, :server_experience_gained, _}

    use_item(ctx.state, 1, ctx.guid)

    # Nothing to add: no rest packet (the client's handler ignores a 0/0 one anyway).
    refute_received {:sent, :server_experience_gained, _}
    assert rest_pool(ctx) == cap
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp enter(zone, guid, character, level) do
    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: level,
      position: @position,
      health: 10_000,
      max_health: 10_000
    }

    :ok = Instance.enter(zone, player, character, connection())
  end

  # ClientItemUse: CastingId, Location, TargetUnitId, TargetLocation, Position.
  defp use_item(state, slot, target) do
    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(77 + slot)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(target)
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
  defp kill(%{zone: {@illium, _} = zone, guid: player}) do
    position = {1060.0, 10.0, 1000.0}
    {:ok, guid} = CreatureManager.spawn_creature(1, position, @illium)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: @snowstalker, level: @level},
            ai: AI.new(position, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    {:ok, :killed, _} = CreatureManager.damage_creature(@illium, guid, player, 100_000_000)
  end

  defp experience do
    assert_receive {:sent, :server_experience_gained, data}, 5_000

    <<total::little-32, rest::little-signed-32, 0::little-32, reason::little-32, _::binary>> =
      data

    %{total: total, rest: rest, reason: reason}
  end

  defp rest_pool(%{zone: zone, guid: guid}) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    state.player_info[guid].character.rest_bonus_xp
  end

  defp set_pool(%{zone: zone, guid: guid}, pool) do
    :sys.replace_state(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      fn state ->
        put_in(state.player_info[guid].character.rest_bonus_xp, pool)
      end
    )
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
