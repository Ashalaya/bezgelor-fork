defmodule BezgelorProtocol.ServerMessages do
  @moduledoc """
  Reads the messages the server sends, as a client does: for the body of a bot (`apps/bezgelor_bots`), which
  knows only what a client is told.

  `decode/2` gives a map, or nil for a message nobody needs here. Some messages are read only as far as a bot needs
  them. The layouts are those of the encoders (`write/2` under `packets/`), which the real client's parser accepts;
  the tests read the golden messages of the Python bot kit (`tools/botkit`) and compare every field.
  """

  alias BezgelorProtocol.BitStream, as: B
  alias BezgelorProtocol.Opcode

  @decoded ~w(
    server_change_world server_player_changed server_instance_settings server_movement_control server_player_create
    server_player_entered_world server_character_select_fail server_entity_create server_entity_destroy
    server_entity_command server_entity_health_update server_player_health_update server_entity_stat_update_integer
    server_entity_stat_update_float server_entity_properties_update server_entity_death_state
    server_unit_entered_combat server_entity_target_unit server_quest_init server_quest_state_change
    server_quest_objective_update server_combat_log server_chat server_spell_cast_result server_spell_start
    server_spell_confirm_cast server_spell_finish server_spell_go server_loot_notify server_loot_grant
    server_spell_effect_result_announce
    server_dialog_start server_experience_gained server_action_set server_item_add server_item_delete
    server_item_move server_item_swap server_item_stack_count_update server_generic_error server_resurrection_show
    server_spell_cooldown_start server_vendor_items_updated server_group_invite_received server_group_join
    server_group_member_add server_group_remove server_group_leave server_group_send_ready_check
  )a

  @names for name <- @decoded,
             {:ok, id} <- [Opcode.fetch(name)],
             into: %{},
             do: {id, Opcode.canonical(name)}

  @doc "The name of a server message this module reads, by its opcode, else nil."
  @spec name(non_neg_integer()) :: atom() | nil
  def name(opcode), do: Map.get(@names, opcode)

  @doc "The message as a map, `nil` when it is not one of those read here, `:error` when it cannot be read."
  @spec decode(non_neg_integer() | atom(), binary()) :: map() | nil | :error
  def decode(opcode, payload) when is_integer(opcode) do
    case name(opcode) do
      nil -> nil
      name -> read(name, payload)
    end
  end

  def decode(name, payload) when is_atom(name), do: decode(Opcode.to_integer(name), payload)

  defp read(name, payload) do
    message(name, B.new(payload))
  catch
    :throw, _ -> :error
  end

  # -- entering a world ---------------------------------------------------------------------------

  defp message(:server_change_world, r) do
    {[world, position, yaw], _} = B.take(r, [15, :vector, :float])
    %{world_id: world, position: position, yaw: yaw}
  end

  defp message(:server_player_changed, r), do: %{guid: first(r, 32)}

  defp message(:server_instance_settings, r) do
    {[difficulty, prime, flags, interval], _} = B.take(r, [2, 32, 8, 32])
    %{difficulty: difficulty, prime_level: prime, flags: flags, update_interval_ms: interval}
  end

  defp message(:server_movement_control, r) do
    {[ticket, immediate, unit], _} = B.take(r, [32, :flag, 32])
    %{ticket: ticket, immediate: immediate, unit_id: unit}
  end

  # The inventory, the money and the experience; the rest is not read.
  defp message(:server_player_create, r) do
    {count, r} = B.read(r, 32)
    {items, r} = B.many(r, count, &inventory_item/1)
    {money, r} = B.take(r, List.duplicate(64, 16))
    {[xp, rest_xp], _} = B.take(r, [32, 32])
    money = for {amount, id} <- Enum.with_index(money, 1), amount > 0, into: %{}, do: {id, amount}
    %{items: Enum.map(items, &elem(&1, 0)), money: money, xp: xp, rest_xp: rest_xp}
  end

  defp message(:server_player_entered_world, _r), do: %{}
  defp message(:server_character_select_fail, r), do: %{result: first(r, 3)}

  # -- units ----------------------------------------------------------------------------------------

  defp message(:server_entity_create, r) do
    {[guid, type], r} = B.take(r, [32, 6])
    {model, r} = model(type, r)
    {[_flags, count], r} = B.take(r, [8, 5])
    {stats, r} = B.many(r, count, &stat/1)
    {[_time, count], r} = B.take(r, [32, 5])
    {commands, r} = B.many(r, count, &command/1)
    {count, r} = B.read(r, 8)
    {properties, r} = B.many(r, count, &property/1)
    {count, r} = B.read(r, 7)
    {_visuals, r} = B.take(r, [{:skip, count * (7 + 15 + 14 + 32)}])
    {count, r} = B.read(r, 9)
    {_spells, r} = B.many(r, count, &spell_init/1)
    {[faction, _faction2, tag_owner], _} = B.take(r, [{:skip, 32}, 14, 14, 32])

    %{
      guid: guid,
      type: type,
      model: model,
      stats: Map.new(stats),
      properties: Map.new(properties),
      position: position_of(commands),
      yaw: yaw_of(commands),
      faction: faction,
      tag_owner: tag_owner
    }
  end

  defp message(:server_entity_destroy, r), do: %{guid: first(r, 32)}

  defp message(:server_entity_command, r) do
    {[guid, time, reset, controlled, count], r} = B.take(r, [32, 32, :flag, :flag, 5])
    {commands, _} = B.many(r, count, &command/1)

    %{
      guid: guid,
      time: time,
      time_reset: reset,
      server_controlled: controlled,
      commands: commands,
      position: position_of(commands),
      yaw: yaw_of(commands)
    }
  end

  defp message(op, r) when op in [:server_entity_health_update, :server_player_health_update] do
    {[unit, health], _} = B.take(r, [32, 32])
    %{unit_id: unit, health: health}
  end

  defp message(:server_entity_stat_update_integer, r) do
    {[unit, stat, value], _} = B.take(r, [32, 5, 32])
    %{unit_id: unit, stat: stat, value: value}
  end

  defp message(:server_entity_stat_update_float, r) do
    {[unit, stat, value], _} = B.take(r, [32, 5, :float])
    %{unit_id: unit, stat: stat, value: value}
  end

  defp message(:server_entity_properties_update, r) do
    {[unit, count], r} = B.take(r, [32, 8])
    {properties, _} = B.many(r, count, &property/1)
    %{unit_id: unit, properties: Map.new(properties)}
  end

  defp message(:server_entity_death_state, r) do
    {[unit, dead], _} = B.take(r, [32, :flag])
    %{unit_id: unit, dead: dead}
  end

  defp message(:server_unit_entered_combat, r) do
    {[unit, in_combat], _} = B.take(r, [32, :flag])
    %{unit_id: unit, in_combat: in_combat}
  end

  defp message(:server_entity_target_unit, r) do
    {[unit, target], _} = B.take(r, [32, 32])
    %{unit_id: unit, target_id: target}
  end

  # -- quests ----------------------------------------------------------------------------------------

  defp message(:server_quest_init, r) do
    {count, r} = B.read(r, 32)

    {completed, r} =
      B.many(r, count, fn r -> with {[id], r} <- B.take(r, [15, {:skip, 1}]), do: {id, r} end)

    {count, r} = B.read(r, 32)

    {inactive, r} =
      B.many(r, count, fn r ->
        {[id, state], r} = B.take(r, [15, 4])
        {%{quest_id: id, state: state, objectives: []}, r}
      end)

    {count, r} = B.read(r, 32)

    {active, _} =
      B.many(r, count, fn r ->
        {[id, state, count], r} = B.take(r, [15, 4, {:skip, 64}, 32])
        {objectives, r} = B.take(r, List.duplicate(32, count))
        {_, r} = B.take(r, [{:skip, 32 + count * 32}])
        {%{quest_id: id, state: state, objectives: objectives}, r}
      end)

    %{completed: completed, inactive: inactive, active: active}
  end

  defp message(:server_quest_state_change, r) do
    {[quest, state], _} = B.take(r, [15, 32])
    %{quest_id: quest, state: state}
  end

  defp message(:server_quest_objective_update, r) do
    {[quest, index, progress], _} = B.take(r, [15, 32, 32])
    %{quest_id: quest, index: index, progress: progress}
  end

  # -- combat ----------------------------------------------------------------------------------------

  defp message(:server_combat_log, r) do
    {type, r} = B.read(r, 6)
    combat_log(type, r)
  end

  defp message(:server_spell_cast_result, r) do
    {[cast, spell, result], _} = B.take(r, [32, 18, 9])
    %{client_cast_id: cast, spell4_id: spell, result: result}
  end

  defp message(:server_spell_start, r) do
    {[cast, spell, caster, target, position, yaw], r} =
      B.take(r, [32, 18, {:skip, 36}, 32, {:skip, 16}, 32, :vector, :float])

    {count, r} = B.read(r, 8)
    {count, r} = with {_, r} <- B.take(r, [{:skip, count * 200}]), do: B.read(r, 8)
    {telegraphs, r} = B.many(r, count, &telegraph/1)

    %{
      # A press of the caster's, not a spell that follows from another
      pressed: B.read(r, 1) |> elem(0) == 1,
      cast_id: cast,
      spell4_id: spell,
      caster_id: caster,
      target_id: target,
      position: position,
      yaw: yaw,
      telegraphs: telegraphs
    }
  end

  defp message(:server_spell_confirm_cast, r) do
    {[client, server, target], _} = B.take(r, [32, 32, 32])
    %{client_cast_id: client, cast_id: server, target_id: target}
  end

  defp message(:server_spell_finish, r), do: %{cast_id: first(r, 32)}

  # A direct hit's damage is here, a damage tick's in the combat log.
  defp message(:server_spell_go, r) do
    {[cast, count], r} = B.take(r, [32, {:skip, 1 + 96}, 8])
    {targets, _} = B.many(r, count, &spell_target/1)
    %{cast_id: cast, targets: targets}
  end

  # A hit that lands after the cast went off: a damage-over-time tick, a creature's hit at its impact.
  defp message(:server_spell_effect_result_announce, r) do
    {[cast, unit, count], r} = B.take(r, [32, {:skip, 19}, 32, 8])
    {hits, _} = B.many(r, count, &effect_result/1)
    %{cast_id: cast, targets: [%{unit_id: unit, hits: hits}]}
  end

  defp message(:server_spell_cooldown_start, r) do
    {[spell, ms], _} = B.take(r, [{:skip, 3}, 18, {:skip, 32}, 32])
    %{spell4_id: spell, ms: ms}
  end

  # -- loot and items -----------------------------------------------------------------------------------

  defp message(:server_loot_notify, r) do
    {[owner, count], r} = B.take(r, [32, {:skip, 33}, 32])
    {items, _} = B.many(r, count, &loot_item/1)
    %{owner_id: owner, items: items}
  end

  defp message(:server_loot_grant, r) do
    {[owner, looter], r} = B.take(r, [32, 32])
    {item, _} = loot_item(r)
    %{owner_id: owner, looter_id: looter, item: item}
  end

  defp message(:server_item_add, r) do
    {{item, reason}, _} = inventory_item(r)
    %{item: item, reason: reason}
  end

  defp message(:server_item_delete, r), do: %{guid: first(r, 64)}

  defp message(:server_item_move, r) do
    {move, _} = drag_drop(r)
    %{moves: [move]}
  end

  defp message(:server_item_swap, r) do
    {moves, _} = B.many(r, 2, &drag_drop/1)
    %{moves: moves}
  end

  defp message(:server_item_stack_count_update, r) do
    {[guid, count], _} = B.take(r, [64, 32])
    %{guid: guid, count: count}
  end

  defp message(:server_vendor_items_updated, r) do
    {[guid, count], r} = B.take(r, [32, 32])
    {[count], r} = B.take(r, [{:skip, count * 64}, 32])

    {items, r} =
      B.many(r, count, fn r ->
        {[index, item], r} =
          B.take(r, [
            32,
            {:skip, 4},
            32,
            {:skip, 32 + 32 + 17 + 32 + 32 + 32 + 64 + 32 + 2 * (3 + 64)}
          ])

        {%{index: index, item_id: item}, r}
      end)

    {[buy, sell], _} = B.take(r, [:float, :float])
    %{guid: guid, items: items, buy_multiplier: buy, sell_multiplier: sell}
  end

  # -- talk, experience, abilities -----------------------------------------------------------------------

  defp message(:server_chat, r) do
    {[channel, gm, own, from_id, from, _realm, _presence, text, formats], r} =
      B.take(r, [
        14,
        {:skip, 64},
        :flag,
        :flag,
        {:skip, 1 + 14},
        64,
        :string,
        :string,
        3,
        :string,
        5
      ])

    {_, r} = B.many(r, formats, &chat_format/1)
    {[unit], _} = B.take(r, [{:skip, 1 + 16}, 32])

    %{
      channel: channel,
      gm: gm,
      self: own,
      from_id: from_id,
      from: from,
      text: text,
      unit_id: unit
    }
  end

  defp message(:server_dialog_start, r), do: %{unit_id: first(r, 32)}

  defp message(:server_experience_gained, r) do
    {[total, rest, reason, unit], _} = B.take(r, [32, 32, {:skip, 32}, 32, 32])
    %{total: total, rest: rest, reason: reason, unit_id: unit}
  end

  defp message(:server_action_set, r) do
    {[spec, unlocked, result, count], r} = B.take(r, [3, 2, 6, 6])

    {slots, _} =
      B.many(r, count, fn r ->
        {[type, object], r} = B.take(r, [4, {:skip, 9 + 32}, 32])
        {{type, object}, r}
      end)

    # Type 4 is an ability of the spell book: the object is its Spell4Base
    abilities =
      for {{4, base}, slot} <- Enum.with_index(slots), base != 0, into: %{}, do: {slot, base}

    %{spec: spec, unlocked: unlocked, result: result, abilities: abilities}
  end

  defp message(:server_generic_error, r), do: %{error: first(r, 8)}

  defp message(:server_resurrection_show, r) do
    {[ghost, cost, wait, dead, flags, _by_caster, wake_ms, force_ms], _} =
      B.take(r, [32, 32, 32, :flag, 8, :flag, 32, 32])

    %{
      ghost_id: ghost,
      cost: cost,
      wait_ms: wait,
      dead: dead,
      flags: flags,
      wake_here_ms: wake_ms,
      force_ms: force_ms
    }
  end

  # -- groups -------------------------------------------------------------------------------------------

  defp message(:server_group_invite_received, r) do
    {[group, _leader, inviter, count], r} = B.take(r, [64, 32, 32, 32])
    {members, _} = B.many(r, count, &group_character/1)
    %{group_id: group, from: Enum.at(members, inviter)[:name], members: members}
  end

  defp message(:server_group_join, r) do
    {[_realm, joiner, group, flags, count], r} =
      B.take(r, [14, 64, 64, 32, 32, {:skip, 32 + 3 + 3 + 4 + 2}])

    {members, r} = B.many(r, count, &group_member/1)
    {[_realm, leader], _} = B.take(r, [14, 64])
    %{joiner_id: joiner, group_id: group, flags: flags, members: members, leader_id: leader}
  end

  defp message(:server_group_member_add, r) do
    {[group], r} = B.take(r, [64, {:skip, 32}])
    {member, _} = group_member(r)
    %{group_id: group, member: member}
  end

  defp message(:server_group_remove, r) do
    {[group, character], _} = B.take(r, [64, {:skip, 32 + 14}, 64])
    %{group_id: group, character_id: character}
  end

  defp message(:server_group_leave, r) do
    {[group, reason], _} = B.take(r, [64, 4])
    %{group_id: group, reason: reason}
  end

  defp message(:server_group_send_ready_check, r) do
    {[group, character], _} = B.take(r, [64, {:skip, 14}, 64])
    %{group_id: group, character_id: character}
  end

  # -- parts ------------------------------------------------------------------------------------------------

  defp first(r, field), do: r |> B.read(field) |> elem(0)

  # A link or a colour in a line of chat. Nothing of it is needed but its length.
  defp chat_format(r) do
    {[type], r} = B.take(r, [4, {:skip, 32}])
    {_, r} = B.take(r, [{:skip, chat_format_bits(type)}])

    if type == 8 do
      {[count], r} = B.take(r, [3])
      {[count], r} = B.take(r, [{:skip, count * 32}, 4])
      {_, r} = B.take(r, [{:skip, count * 32}])
      {nil, r}
    else
      {nil, r}
    end
  end

  defp chat_format_bits(type) when type in [0, 2, 3], do: 1
  defp chat_format_bits(type) when type in [1, 7, 11], do: 32
  defp chat_format_bits(4), do: 18
  defp chat_format_bits(5), do: 15
  defp chat_format_bits(6), do: 14
  defp chat_format_bits(8), do: 64 + 18 + 64 + 64 + 32 + 64 + 32 + 32 + 8 + 18
  defp chat_format_bits(9), do: 64
  defp chat_format_bits(10), do: 14 + 64
  defp chat_format_bits(_), do: throw(:unknown_chat_format)

  # The models of the entity types, as far as they matter: the creature, or the person.
  defp model(type, r) when type in [0, 8, 10, 11, 13, 32] do
    {[creature], r} = B.take(r, [18, {:skip, 8}])
    {%{creature_id: creature}, r}
  end

  defp model(type, r) when type in [1, 2, 4, 5, 6, 12, 16, 19, 21, 30, 33], do: creature(r, 0)
  defp model(type, r) when type in [3, 9], do: vehicle(r, 0)
  defp model(7, r), do: vehicle(r, 32)
  defp model(type, r) when type in [14, 29], do: creature(r, 32)
  defp model(15, r), do: skipped(r, 14 + 15 + 6)
  defp model(17, r), do: creature(r, 2 + 14)

  defp model(18, r) do
    {[creature, item, count, type], r} = B.take(r, [18, 32, 32, 4])
    {%{creature_id: creature, item_id: item, item_count: count, loot_type: type}, r}
  end

  defp model(20, r) do
    {person, r} = person(r)
    {[pets], r} = B.take(r, [8])
    {[guild, guilds], r} = B.take(r, [{:skip, pets * 32}, :string, {:skip, 4}, 5])
    {[bones], r} = B.take(r, [{:skip, guilds * 64}, 6])
    {_, r} = B.take(r, [{:skip, bones * 32 + 3 + 8 + 14}])
    {Map.put(person, :guild_name, guild), r}
  end

  defp model(22, r) do
    {[name, count], r} = B.take(r, [:string, 8])
    {_, r} = B.take(r, [{:skip, count * (2 + 96 + 96 + 32)}])
    {%{name: name}, r}
  end

  defp model(23, r) do
    {person, r} = person(r)
    {[guild, guilds], r} = B.take(r, [:string, {:skip, 4}, 5])
    {[bones], r} = B.take(r, [{:skip, guilds * 64}, 6])
    {_, r} = B.take(r, [{:skip, bones * 32 + 14}])
    {Map.put(person, :guild_name, guild), r}
  end

  defp model(type, r) when type in [24, 27] do
    {[creature, owner, name], r} =
      B.take(r, [18, 32, {:skip, if(type == 24, do: 15, else: 0)}, :string])

    {%{creature_id: creature, owner_id: owner, name: name}, r}
  end

  defp model(25, r), do: creature(r, 32 + 15)
  defp model(type, r) when type in [26, 28], do: skipped(r, 1)
  defp model(31, r), do: creature(r, 64)
  defp model(type, r) when type in [34, 35], do: creature(r, 14)

  defp model(36, r) do
    {[creature, count], r} = B.take(r, [18, 16])
    {_, r} = B.take(r, [{:skip, count * 32}])
    {%{creature_id: creature}, r}
  end

  defp model(_type, _r), do: throw(:unknown_entity_type)

  defp creature(r, more) do
    {[creature], r} = B.take(r, [18, {:skip, more}])
    {%{creature_id: creature}, r}
  end

  defp vehicle(r, owner) do
    {[creature, seats], r} = B.take(r, [18, {:skip, 14 + owner}, 3])
    {_, r} = B.take(r, [{:skip, seats * (2 + 3 + 32)}])
    {%{creature_id: creature}, r}
  end

  defp skipped(r, bits), do: {%{}, r |> B.take([{:skip, bits}]) |> elem(1)}

  defp person(r) do
    {[id, name, race, class, sex], r} =
      B.take(r, [64, {:skip, 14}, :string, 5, 5, 2, {:skip, 64}])

    {%{character_id: id, name: name, race: race, class: class, sex: sex}, r}
  end

  defp stat(r) do
    {[stat, type], r} = B.take(r, [5, 2])

    case type do
      1 -> with {value, r} <- B.read(r, :float), do: {{stat, value}, r}
      2 -> with {[value], r} <- B.take(r, [32, {:skip, 32}]), do: {{stat, value}, r}
      _ -> with {value, r} <- B.read(r, 32), do: {{stat, value}, r}
    end
  end

  defp property(r) do
    {[property, _base, value], r} = B.take(r, [8, :float, :float])
    {{property, value}, r}
  end

  # A spell already running on a unit that comes into view.
  defp spell_init(r) do
    {[count], r} = B.take(r, [{:skip, 32 + 32 + 32 + 18 + 1}, 32])
    {_, r} = B.many(r, count, &spell_target/1)
    {count, r} = B.read(r, 8)
    {[count], r} = B.take(r, [{:skip, count * 200}, 8])
    {_, r} = B.take(r, [{:skip, count * 216}])
    {nil, r}
  end

  defp spell_target(r) do
    {[unit, result, count], r} = B.take(r, [32, {:skip, 8 + 8 + 16}, 4, 8])
    {effects, r} = B.many(r, count, &spell_effect/1)
    hits = Enum.reject(effects, &is_nil/1)
    {%{unit_id: unit, result: result, hits: hits}, r}
  end

  defp spell_effect(r) do
    {[kind], r} = B.take(r, [{:skip, 19 + 32 + 32 + 32}, 2])

    if kind == 1 do
      effect_result(r)
    else
      {_, r} = B.read(r, 1)
      {nil, r}
    end
  end

  # SpellTargetInfo.write_effect_result/2
  defp effect_result(r) do
    {[_raw, _scaled, absorbed, shield, damage, _overkill, _glance, killed, result, type, more], r} =
      B.take(r, [32, 32, 32, 32, 32, 32, 32, :flag, 4, 3, 8])

    {_, r} = B.take(r, [{:skip, more * (7 * 32 + 3)}])

    {%{
       damage: damage,
       shield: shield,
       absorbed: absorbed,
       killed: killed,
       result: result,
       type: type
     }, r}
  end

  defp telegraph(r) do
    {[id, unit, position, yaw], r} = B.take(r, [16, 32, {:skip, 8}, :vector, :float, {:skip, 32}])
    {%{telegraph_id: id, unit_id: unit, position: position, yaw: yaw}, r}
  end

  defp combat_log(3, r) do
    {[amount, _raw, shield, absorbed, overkill, _glance, _vulnerable, killed, periodic, type], r} =
      B.take(r, [32, 32, 32, 32, 32, 32, :flag, :flag, :flag, 3, {:skip, 8}])

    cast_data(r, %{
      kind: :damage,
      amount: amount,
      shield: shield,
      absorbed: absorbed,
      overkill: overkill,
      killed: killed,
      periodic: periodic,
      damage_type: type
    })
  end

  defp combat_log(12, r) do
    {[amount, overheal], r} = B.take(r, [32, 32, {:skip, 32 + 8}])
    cast_data(r, %{kind: :heal, amount: amount, overheal: overheal})
  end

  defp combat_log(17, r), do: r |> B.take([{:skip, 1}]) |> elem(1) |> cast_data(%{kind: :deflect})
  defp combat_log(18, r), do: cast_data(r, %{kind: :immune})
  defp combat_log(_type, _r), do: %{kind: :other}

  defp cast_data(r, entry) do
    {[caster, target, spell, result], _} = B.take(r, [32, 32, 18, 4])
    Map.merge(entry, %{caster_id: caster, target_id: target, spell4_id: spell, result: result})
  end

  # Type 0 is an item (item_id), 2 cash (item_id is the currency).
  defp loot_item(r) do
    {[unit, type, item, amount, can, roll, masters], r} =
      B.take(r, [32, 32, 32, 32, :flag, :flag, {:skip, 2 + 32 + 64 + 32 + 32}, 32])

    {_, r} = B.take(r, [{:skip, masters * (14 + 64)}])

    {%{
       unit_id: unit,
       type: type,
       item_id: item,
       amount: amount,
       can_loot: can,
       requires_roll: roll
     }, r}
  end

  # NetworkItem.write_inventory_item/3. In the Ability location (4) the item is a Spell4Base.
  defp inventory_item(r) do
    {[guid, item, location, index, count, charges, durability, chips], r} =
      B.take(r, [
        64,
        {:skip, 64},
        18,
        9,
        32,
        32,
        32,
        {:skip, 64 + 32 + 64},
        :float,
        {:skip, 32 + 8 + 32 + 32 + 32 + 2 * (3 + 32 + 32) + 18},
        3
      ])

    {[glyphs], r} = B.take(r, [{:skip, chips * 32}, 4])
    {[more], r} = B.take(r, [{:skip, glyphs * 32}, 6])
    {[level, reason], r} = B.take(r, [{:skip, more * (14 + 64)}, 32, 6])

    item = %{
      guid: guid,
      item_id: item,
      location: location,
      index: index,
      count: count,
      charges: charges,
      durability: durability,
      level: level
    }

    {{item, reason}, r}
  end

  # NetworkItem.write_drag_drop/4: the location above the low 8 bits of `location <<< 8 ||| index`.
  defp drag_drop(r) do
    {[guid, index, location], r} = B.take(r, [64, 8, 56])
    {%{guid: guid, location: location, index: index}, r}
  end

  defp group_member(r) do
    {[_realm, id, flags], r} = B.take(r, [14, 64, 32])
    {character, r} = group_character(r)
    {index, r} = B.read(r, 32)
    {Map.merge(character, %{character_id: id, flags: flags, index: index}), r}
  end

  # Group.write_character/2
  defp group_character(r) do
    {[name, faction, race, class, sex, level], r} =
      B.take(r, [
        :string,
        14,
        14,
        14,
        2,
        7,
        {:skip,
         7 + 3 + 17 + 16 + 5 * (16 + 8) + 14 + 64 + 32 + 12 * 16 + 14 + 15 + 32 + 32 + 1 + 32 + 32 +
           32}
      ])

    {%{name: name, faction: faction, race: race, class: class, sex: sex, level: level}, r}
  end

  # -- entity commands -----------------------------------------------------------------------------------

  # One command of an entity's movement: {name, values}. All are read, because the next one starts where the last
  # one ends; only those that place or turn the unit are told apart.
  defp command(r) do
    {id, r} = B.read(r, 5)
    command(id, r)
  end

  defp command(id, r) when id in [0, 1, 24, 27], do: other(r, [32])
  defp command(2, r), do: one(r, :position)
  defp command(3, r), do: keys(r, 10, :vector, :position_keys)

  defp command(4, r) do
    {count, r} = B.read(r, 10)
    {points, r} = B.take(r, List.duplicate(:vector, count))
    {[speed, _type, _mode, offset], r} = B.take(r, [:half, 2, 4, 32, {:skip, 1}])
    {{:path, %{points: points, speed: speed, offset_ms: offset}}, r}
  end

  defp command(5, r), do: other(r, [{:skip, 32 + 32 + 32 + 48 + 4 + 32 + 1 + 1 + 1}])
  defp command(6, r), do: counted(r, 10, 32, 16 + 32 + 32 + 32 + 48 + 4 + 32 + 32 + 1 + 1)
  defp command(7, r), do: other(r, [{:skip, 96 + 96 + 32 + 32 + 32 + 1}])

  defp command(id, r) when id in [8, 11] do
    {[vector], r} = B.take(r, [:half_vector, {:skip, 1}])
    {{if(id == 8, do: :velocity, else: :move), vector}, r}
  end

  defp command(id, r) when id in [9, 12], do: keys(r, 10, :half_vector, :other)
  defp command(id, r) when id in [10, 13, 21, 26, 29], do: other(r, [1])
  defp command(14, r), do: one(r, :rotation)
  defp command(15, r), do: keys(r, 10, :vector, :rotation_keys)
  defp command(16, r), do: other(r, [{:skip, 32 + 16 + 32 + 4 + 32 + 1 + 1}])
  defp command(17, r), do: counted(r, 10, 32, 16 + 32 + 32 + 32 + 4 + 32 + 32 + 1)

  defp command(18, r) do
    {[unit], r} = B.take(r, [32, {:skip, 1}])
    {{:face_unit, unit}, r}
  end

  defp command(19, r), do: one(r, :face_position)
  defp command(20, r), do: other(r, [{:skip, 96 + 32 + 16 + 32 + 1}])
  defp command(22, r), do: other(r, [{:skip, 17}])
  defp command(23, r), do: counted(r, 8, 32 + 16, 2 + 32 + 1)
  defp command(id, r) when id in [25, 28], do: counted(r, 8, 64, 32)
  defp command(_id, _r), do: throw(:unknown_entity_command)

  defp one(r, name) do
    {[vector], r} = B.take(r, [:vector, {:skip, 1}])
    {{name, vector}, r}
  end

  defp keys(r, bits, kind, name) do
    {count, r} = B.read(r, bits)
    {_times, r} = B.take(r, [{:skip, count * 32}])
    {values, r} = B.take(r, List.duplicate(kind, count))
    {_, r} = B.take(r, [{:skip, 2 + 32 + 1}])
    {{name, values}, r}
  end

  defp counted(r, bits, each, after_all) do
    {count, r} = B.read(r, bits)
    other(r, [{:skip, count * each + after_all}])
  end

  defp other(r, fields), do: {{:other, nil}, r |> B.take(fields) |> elem(1)}

  # Where the commands leave the unit: the last position, or the end of a path.
  defp position_of(commands) do
    Enum.reduce(commands, nil, fn
      {:position, position}, _ -> position
      {:path, %{points: [_ | _] = points}}, _ -> List.last(points)
      {:position_keys, [_ | _] = keys}, _ -> List.last(keys)
      _, found -> found
    end)
  end

  defp yaw_of(commands) do
    Enum.reduce(commands, nil, fn
      {:rotation, {yaw, _, _}}, _ -> yaw
      {:rotation_keys, [_ | _] = keys}, _ -> keys |> List.last() |> elem(0)
      _, found -> found
    end)
  end
end
