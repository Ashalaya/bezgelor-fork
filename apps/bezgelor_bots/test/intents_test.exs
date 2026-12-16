defmodule BezgelorBots.IntentsTest do
  @moduledoc "What a bot may not do, whatever its program asks: the rules of BezgelorBots.Intents."
  use ExUnit.Case, async: true

  alias BezgelorBots.{Intents, View}

  @bot 1
  @foe 2
  @person 3

  defp unit(changes) do
    Map.merge(
      %{
        kind: "creature",
        bot: false,
        name: "x",
        character_id: nil,
        position: {0.0, 0.0, 0.0},
        was: {0.0, 0.0, 0.0},
        target: nil,
        tag_owner: nil
      },
      Map.new(changes)
    )
  end

  defp person(changes), do: unit([kind: "player", character_id: 33] ++ changes)

  defp view(units, changes \\ []),
    do:
      struct(
        %View{guid: @bot, character_id: 11, position: {0.0, 0.0, 0.0}},
        [units: units] ++ changes
      )

  defp ask(view, intent), do: Intents.plan(view, intent, 1)

  defp attack(units, changes \\ []),
    do: units |> view(changes) |> ask(%{"intent" => "attack", "target" => @foe})

  describe "a creature is a person's" do
    test "when they target it, it targets them, or they tagged it, at any distance" do
      far = {500.0, 0.0, 0.0}
      still = [position: far, was: far]

      assert {:refuse, :yield_to_player, _} =
               attack(%{@foe => unit([]), @person => person([target: @foe] ++ still)})

      assert {:refuse, :yield_to_player, _} =
               attack(%{@foe => unit(target: @person), @person => person(still)})

      assert {:refuse, :yield_to_player, _} =
               attack(%{@foe => unit(tag_owner: @person), @person => person(still)})

      assert {:send, _, _} = attack(%{@foe => unit([]), @person => person(still)})
    end

    test "when they come nearer to it within 30 m; not when they stand or leave" do
      at = fn now, before ->
        attack(%{
          @foe => unit([]),
          @person => person(position: {now, 0.0, 0.0}, was: {before, 0.0, 0.0})
        })
      end

      assert {:refuse, :yield_to_player, _} = at.(29.0, 30.0)
      assert {:send, _, _} = at.(29.0, 29.0)
      assert {:send, _, _} = at.(29.0, 28.0)
      assert {:send, _, _} = at.(31.0, 32.0)
    end

    test "not when it fights the bot already, the other is a bot, or the person is in the bot's group" do
      after_it = [target: @foe]
      assert {:send, _, _} = attack(%{@foe => unit(target: @bot), @person => person(after_it)})

      assert {:send, _, _} =
               attack(%{@foe => unit([]), @person => person([bot: true] ++ after_it)})

      assert {:send, _, _} =
               attack(%{@foe => unit([]), @person => person(after_it)},
                 group: %{id: 1, leader: 33, members: %{33 => %{}}}
               )
    end

    test "and casting at it is the same" do
      items = %{5 => %{location: 4, index: 7, item_id: 900}}

      cast = fn units ->
        units
        |> view(abilities: %{0 => 900}, items: items)
        |> ask(%{"intent" => "cast", "slot" => 0, "target" => @foe})
      end

      assert {:refuse, :yield_to_player, _} =
               cast.(%{@foe => unit([]), @person => person(target: @foe)})

      assert {:send, [client_cast_spell: payload], await: {:cast, 1}} = cast.(%{@foe => unit([])})
      # The place in the ability book, not the slot
      assert payload == BezgelorProtocol.ClientMessages.cast_spell(1, 7, @foe)
    end
  end

  test "a node or an object with a person within 40 m is left to them" do
    use_it = fn at ->
      %{@foe => unit(kind: "node"), @person => person(position: {at, 0.0, 0.0})}
      |> view()
      |> ask(%{"intent" => "activate", "target" => @foe})
    end

    assert {:refuse, :yield_to_player, _} = use_it.(39.0)
    assert {:send, _, _} = use_it.(41.0)
  end

  test "dead, a bot can only come back, talk or leave its group" do
    dead = view(%{@foe => unit([])}, dead: true, ghost: 77)
    assert {:refuse, :dead, _} = ask(dead, %{"intent" => "attack", "target" => @foe})
    assert {:refuse, :dead, _} = ask(dead, %{"intent" => "move_to", "pos" => [1, 0, 0]})
    assert {:send, [client_resurrect_accept: payload], []} = ask(dead, %{"intent" => "resurrect"})
    assert payload == BezgelorProtocol.ClientMessages.resurrect_accept(77)
    assert {:refuse, :not_dead, _} = ask(view(%{}), %{"intent" => "resurrect"})
  end

  describe "a quest an item starts" do
    # The item at bag index 3 starts quest 5501 when used, as Item2 quest2IdActivation says.
    defp bags(starts_quest),
      do:
        view(%{},
          items: %{
            900 => %{item_id: 41, count: 1, location: 1, index: 3, starts_quest: starts_quest}
          }
        )

    test "is accepted from the item, with the item's place, as the client does" do
      payload = BezgelorProtocol.ClientMessages.quest_accept(5501, 1, 3)

      assert {:send, [client_quest_accept: ^payload], await: {:quest, 5501}} =
               ask(bags(5501), %{"intent" => "accept_quest", "at" => [1, 3]})

      assert {:send, [client_quest_accept: ^payload], _} =
               ask(bags(5501), %{"intent" => "accept_quest", "at" => [1, 3], "quest" => 5501})
    end

    test "is refused for another quest, an item that starts none or an empty slot" do
      assert {:refuse, :invalid, %{field: "quest"}} =
               ask(bags(5501), %{"intent" => "accept_quest", "at" => [1, 3], "quest" => 7})

      assert {:refuse, :not_a_quest_item, _} =
               ask(bags(0), %{"intent" => "accept_quest", "at" => [1, 3]})

      assert {:refuse, :no_such_item, _} =
               ask(bags(5501), %{"intent" => "accept_quest", "at" => [1, 4]})
    end

    test "is not started by using the item: the refusal names the quest" do
      assert {:refuse, :starts_quest, %{quest: 5501}} =
               ask(bags(5501), %{"intent" => "use_item", "at" => [1, 3]})

      assert {:send, [client_item_use: _], _} =
               ask(bags(0), %{"intent" => "use_item", "at" => [1, 3]})
    end
  end

  test "a bot asks only bots into its group" do
    assert {:refuse, :not_a_bot, _} =
             ask(view(%{}), %{"intent" => "invite", "name" => "Some Person"})
  end

  test "no argument of a program's crashes the bot" do
    junk = [
      nil,
      -1,
      1.5,
      "x",
      [],
      %{},
      1.0e300,
      99_999_999_999_999,
      [nil, nil, nil],
      ["a", 0, 0],
      [1, 99_999_999]
    ]

    names =
      ~w(move_to stop face target cast attack resurrect interact activate accept_quest turn_in abandon loot buy
      sell equip use_item say whisper emote accept_invite invite leave_group nonsense)

    fields =
      ~w(pos yaw target slot quest reward index count at text channel to emote name accept as run interrupt)

    full =
      view(%{@foe => unit([])},
        vendor: 5,
        invite: 6,
        group: %{id: 1, leader: 1, members: %{}},
        quests: %{1 => %{state: 2}}
      )

    for name <- names, value <- junk, field <- fields do
      intent = %{
        "pos" => [0, 0, 0],
        "target" => @foe,
        "quest" => 1,
        "index" => 0,
        "slot" => 0,
        "text" => "hi",
        "to" => "A",
        "emote" => 1
      }

      result = ask(full, Map.merge(intent, %{"intent" => name, field => value}))

      assert result == :stop or elem(result, 0) in [:send, :move, :face, :chat, :refuse],
             inspect({name, field, value})
    end

    assert {:refuse, :invalid, _} = ask(full, %{"intent" => 5})
    assert {:refuse, :invalid, _} = ask(full, %{})
  end
end
