defmodule BezgelorBots.Intents do
  @moduledoc """
  What a bot program asks its bot to do, turned into the messages a client sends (docs/design/bot-link.md lists the
  intents). Pure: the view in, messages or a refusal out; `BezgelorBots.Body` sends them.

  Two kinds of rule are kept here, so that no program can go round them:

    * **yielding to people**: a bot does not attack a creature a person is targeting or heading for within
      30 m, and does not use a gathering node or a shared object with a person near (distances: designed values,
      docs/design/designed-values.md, "Bots"). A person of the bot's own group is not in its way;
    * what a client itself refuses to send: anything while loading, a move during a cast, an ability on cooldown.

  Everything else is the server's to refuse, as it is for a player.
  """

  import BezgelorProtocol.ClientMessages, except: [chat: 1]

  alias BezgelorBots.View

  # Metres; chosen, docs/design/designed-values.md.
  @creature_range 30.0
  @node_range 40.0
  @max_move 200.0

  @inventory 1
  @equipped 0
  @slots 0..47

  @type result ::
          {:send, [{atom(), binary()}], keyword()}
          | {:move, {float(), float(), float()}, keyword()}
          | :stop
          | {:face, float()}
          | {:chat, atom(), term()}
          | {:refuse, atom(), map()}

  @doc """
  The messages of an intent. In `{:send, messages, opts}` `await:` names the answer the body waits for before it
  reports the result; without it the result is `sent`. `cast_id` is the client's number for a cast.
  """
  @spec plan(View.t(), map(), pos_integer()) :: result()
  def plan(view, %{"intent" => name} = intent, cast_id) when is_binary(name) do
    if view.dead and name not in ["resurrect", "say", "whisper", "leave_group"],
      do: refuse(:dead),
      else: intent(name, view, intent, cast_id)
  end

  def plan(_view, _intent, _cast_id), do: refuse(:invalid, %{field: "intent"})

  # -- moving ------------------------------------------------------------------------------------------------

  defp intent("move_to", view, %{"pos" => [x, y, z]} = i, _)
       when is_number(x) and is_number(y) and is_number(z) do
    to = {x / 1, y / 1, z / 1}

    cond do
      view.casting != nil and i["interrupt"] != true -> refuse(:casting)
      View.distance(view.position, to) > @max_move -> refuse(:too_far, %{max: @max_move})
      true -> {:move, to, walk: i["run"] == false}
    end
  end

  defp intent("stop", _view, _i, _), do: :stop

  defp intent("face", _view, %{"yaw" => yaw}, _) when is_number(yaw) and abs(yaw) < 100,
    do: {:face, yaw / 1}

  defp intent("face", view, %{"target" => guid}, _) do
    with_unit(view, guid, fn unit -> {:face, yaw(view.position, unit.position)} end)
  end

  # -- fighting ----------------------------------------------------------------------------------------------

  defp intent("target", _view, %{"target" => nil}, _),
    do: send_one(:client_entity_select, entity_select(0))

  defp intent("target", view, %{"target" => guid}, _),
    do: with_unit(view, guid, fn _ -> send_one(:client_entity_select, entity_select(guid)) end)

  defp intent("cast", view, %{"slot" => slot} = i, cast_id) when slot in @slots do
    target = i["target"] || view.guid
    index = View.book_index(view, slot)

    cond do
      index == nil ->
        refuse(:empty_slot)

      view.casting != nil ->
        refuse(:casting)

      target == view.guid ->
        cast(cast_id, index, target, i)

      true ->
        with_unit(view, target, fn unit ->
          yielding(view, target, unit, fn -> cast(cast_id, index, target, i) end)
        end)
    end
  end

  defp intent("attack", view, %{"target" => guid}, _) do
    with_unit(view, guid, fn unit ->
      yielding(view, guid, unit, fn ->
        {:send,
         [
           client_entity_select: entity_select(guid),
           client_cast_default_attack: default_attack()
         ], []}
      end)
    end)
  end

  defp intent("resurrect", view, _i, _) do
    if view.dead,
      do: send_one(:client_resurrect_accept, resurrect_accept(view.ghost || view.guid)),
      else: refuse(:not_dead)
  end

  # -- people, things and quests -----------------------------------------------------------------------------

  defp intent("interact", view, %{"target" => guid} = i, _) do
    type = if i["as"] == "vendor", do: 0x31, else: 0x25
    with_unit(view, guid, fn _unit -> send_one(:client_entity_interact, interact(guid, type)) end)
  end

  defp intent("activate", view, %{"target" => guid}, cast_id) do
    with_unit(view, guid, fn unit ->
      yielding(view, guid, unit, fn ->
        {:send, [client_activate_unit_cast: activate_unit(cast_id, guid)],
         await: {:cast, cast_id}}
      end)
    end)
  end

  # A quest an item starts ("Use to start quest"): the client accepts it with the item's place, and the server
  # checks the item is there. Using the item casts nothing (BezgelorWorld.Handler.ItemUseHandler).
  defp intent("accept_quest", view, %{"at" => [@inventory, index]} = i, _) do
    with_item(view, index, fn item ->
      case {starts_quest(item), i["quest"]} do
        {0, _} ->
          refuse(:not_a_quest_item)

        {id, asked} when asked in [nil, id] ->
          {:send, [client_quest_accept: quest_accept(id, @inventory, index)], await: {:quest, id}}

        _ ->
          refuse(:invalid, %{field: "quest"})
      end
    end)
  end

  defp intent("accept_quest", _view, %{"quest" => id}, _) when id in 1..32_767,
    do: {:send, [client_quest_accept: quest_accept(id)], await: {:quest, id}}

  defp intent("turn_in", view, %{"quest" => id} = i, _) when id in 1..32_767 do
    case {view.quests[id], i["reward"] || 0} do
      {nil, _} ->
        refuse(:no_such_quest)

      {%{state: 2}, reward} when reward in 0..32_767 ->
        {:send, [client_quest_complete: quest_complete(id, reward)], await: {:quest, id}}

      _ ->
        refuse(:quest_not_achieved)
    end
  end

  defp intent("abandon", view, %{"quest" => id}, _) do
    if Map.has_key?(view.quests, id),
      do: {:send, [client_quest_abandon: quest_abandon(id)], await: {:quest, id}},
      else: refuse(:no_such_quest)
  end

  defp intent("loot", _view, _i, _), do: send_one(:client_loot_vacuum, loot_vacuum())

  defp intent("buy", %{vendor: nil}, _i, _), do: refuse(:no_vendor)

  defp intent("buy", _view, %{"index" => index} = i, _) when index in 0..10_000 do
    count = i["count"] || 1

    if count in 1..250,
      do: send_one(:client_vendor_purchase, vendor_purchase(index, count)),
      else: refuse(:invalid, %{field: "count"})
  end

  defp intent("sell", %{vendor: nil}, _i, _), do: refuse(:no_vendor)

  defp intent("sell", view, %{"at" => [@inventory, index]}, _),
    do:
      with_item(view, index, fn _ ->
        send_one(:client_sell_item_to_vendor, vendor_sell({@inventory, index}))
      end)

  defp intent("equip", view, %{"at" => [@inventory, index], "slot" => slot}, _)
       when slot in 0..60,
       do:
         with_item(view, index, fn _ ->
           send_one(:client_item_move, item_move({@inventory, index}, {@equipped, slot}))
         end)

  defp intent("use_item", view, %{"at" => [@inventory, index]} = i, cast_id) do
    with_item(view, index, fn item ->
      case starts_quest(item) do
        0 ->
          {:send, [client_item_use: item_use(cast_id, index, i["target"] || view.guid)],
           await: {:cast, cast_id}}

        # The server refuses to use it (it casts nothing): say what to do instead.
        quest ->
          refuse(:starts_quest, %{quest: quest})
      end
    end)
  end

  # -- talking and groups ------------------------------------------------------------------------------------

  defp intent("say", _view, %{"text" => text} = i, _) when is_binary(text) do
    case {i["channel"] || "say", text?(text)} do
      {_, false} -> refuse(:invalid, %{field: "text"})
      {"say", _} -> {:chat, :say, text}
      {"party", _} -> {:chat, :party, text}
      _ -> refuse(:channel_off)
    end
  end

  defp intent("whisper", _view, %{"to" => to, "text" => text}, _)
       when is_binary(to) and is_binary(text),
       do:
         if(text?(text) and byte_size(to) < 100,
           do: {:chat, :whisper, {to, text}},
           else: refuse(:invalid, %{field: "text"})
         )

  defp intent("emote", _view, %{"emote" => id} = i, _) when id in 1..16_383 do
    target = i["target"] || 0

    if target in 0..0xFFFFFFFF,
      do: send_one(:client_emote, emote(id, target)),
      else: refuse(:invalid, %{field: "target"})
  end

  defp intent("accept_invite", %{invite: nil}, _i, _), do: refuse(:no_invitation)

  defp intent("accept_invite", view, i, _),
    do:
      send_one(
        :client_group_invite_response,
        group_invite_response(view.invite, i["accept"] != false)
      )

  # Only other bots: a bot does not ask people into its group.
  defp intent("invite", view, %{"name" => name}, _)
       when is_binary(name) and byte_size(name) < 100 do
    cond do
      BezgelorDb.BotNames.bot?(BezgelorDb.BotNames.bare(name)) ->
        send_one(:client_group_invite, group_invite(name))

      view ->
        refuse(:not_a_bot)
    end
  end

  defp intent("leave_group", %{group: nil}, _i, _), do: refuse(:no_group)

  defp intent("leave_group", view, _i, _),
    do: send_one(:client_group_leave, group_leave(view.group.id))

  defp intent(name, _view, _i, _)
       when name in ~w(move_to face target cast attack interact activate accept_quest turn_in
                                                  abandon buy sell equip use_item say whisper emote invite),
       do: refuse(:invalid, %{field: "arguments"})

  defp intent(_name, _view, _i, _), do: refuse(:unknown_intent)

  # -- parts -------------------------------------------------------------------------------------------------

  # `release` lets a charging ability go: the same press with its button up.
  defp cast(cast_id, index, target, i),
    do:
      {:send, [client_cast_spell: cast_spell(cast_id, index, target, i["release"] != true)],
       await: {:cast, cast_id}}

  defp send_one(opcode, payload), do: {:send, [{opcode, payload}], []}
  defp refuse(reason, details \\ %{}), do: {:refuse, reason, details}

  # Chat commands are for people: a bot's line starting with one is not sent.
  defp text?(text),
    do:
      String.trim(text) != "" and String.length(text) <= 200 and
        String.first(String.trim(text)) not in ["!", "/"]

  defp with_unit(view, guid, fun) do
    case view.units do
      %{^guid => unit} -> fun.(unit)
      _ -> refuse(:not_in_view)
    end
  end

  defp with_item(view, index, fun) do
    case Enum.find(view.items, fn {_, i} -> i.location == @inventory and i.index == index end) do
      {_, item} -> fun.(item)
      nil -> refuse(:no_such_item)
    end
  end

  @doc "The quest an item in the bot's bags starts when used; 0 when it starts none."
  @spec starts_quest(map()) :: non_neg_integer()
  def starts_quest(%{starts_quest: id}), do: id
  def starts_quest(%{item_id: item_id}), do: BezgelorData.Store.item_quest_activation(item_id)

  defp yielding(view, guid, unit, fun),
    do: if(yields?(view, guid, unit), do: refuse(:yield_to_player), else: fun.())

  @doc "Whether the bot must leave this unit to a person."
  @spec yields?(View.t(), integer(), map()) :: boolean()
  def yields?(_view, _guid, %{kind: "player"}), do: false

  def yields?(view, guid, unit) do
    others =
      for {id, person} <- View.people(view), not View.group_mate?(view, person), do: {id, person}

    cond do
      others == [] ->
        false

      # What is already fighting the bot is the bot's.
      unit.target == view.guid ->
        false

      unit.kind == "creature" ->
        Enum.any?(others, &after?(&1, guid, unit))

      true ->
        Enum.any?(others, fn {_, person} ->
          View.distance(person.position, unit.position) <= @node_range
        end)
    end
  end

  # A person is after a creature: targets it, is its target or the one who tagged it, or comes nearer to it
  # within range.
  defp after?({id, person}, guid, unit) do
    now = View.distance(person.position, unit.position)

    person.target == guid or unit.target == id or unit.tag_owner == id or
      (now <= @creature_range and now < View.distance(person.was, unit.position))
  end

  @doc "The yaw that faces `to` from `from`."
  @spec yaw({float(), float(), float()}, {float(), float(), float()}) :: float()
  def yaw({x1, _, z1}, {x2, _, z2}) when x1 == x2 and z1 == z2, do: 0.0
  def yaw({x1, _, z1}, {x2, _, z2}), do: :math.atan2(-(x2 - x1), -(z2 - z1))
end
