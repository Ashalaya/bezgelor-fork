defmodule BezgelorWorld.Quest.QuestAbilityLinksTest do
  @moduledoc """
  How a SpellSuccess objective's spell reaches the player (bez-wts), one link per describe, with the
  real data of the quests the day-one runs reported as `spell_not_known`:

    * **after a ClientSideInteraction step** - Moodoo Voodoo (6667): "Construct the Moodie Fear
      Fetish" (34608, castMethod 5) is credited once the client answers its window, and the next
      objective's quest ability ("Use the Fear Fetish", 46291) goes on the tracker in the same burst.
      46291 is the Proxy of 34610 "Fear Fetish Mojo" (Spell4Effects 108390); no client table gives
      the player either spell, so the tracker shortcut is the link (a design,
      docs/design/designed-values.md, "Quest abilities");
    * **a quest item** - A Freebot Puzzle (3915): the Helix parts (Item2 7117, 7118, 7119, 7331,
      12052, `quest2IdActivationRequired` 3915) cast "Rebuilding Helix" (25306) when used
      (ItemSpecial 4099...: `spell4IdOnActivate` 25306);
    * **a sequential step** - Unnatural Selection (6918): "Feed Chick Veggie Mash" (38224) waits for
      the collections and the talk before it, and its shortcut with it.

  The server granted all four; the runs' blocker came from the bot (it read the quest log from the
  store, which showed the CSI step done before the shortcut packet was read; and it called an
  objective behind a given-up one "never granted"). `BezgelorWorld.DayOne.Knowledge.waits_on/3` is
  tested here too.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @character_id 4353
  @exile 167
  @dominion 166

  # Moodoo Voodoo
  @moodoo 6667
  @fetish_creation 34_608
  @fear_fetish 46_291
  @fear_fetish_mojo 34_610
  @construct 10_487
  @scare 10_488
  # A Moodie of TargetGroup 9131 (objective 10488's).
  @moodie 30_233

  # A Freebot Puzzle
  @freebot 3915
  @rebuild_helix 25_306
  @rebuild 5197
  @helix_parts [7117, 7118, 7119, 7331, 12_052]

  # Unnatural Selection
  @selection 6918
  @veggie_mash 38_224
  @feed_mash 13_076

  defp info(faction, level),
    do: %{
      character: %{id: nil, level: level, race: 1, class: 1, faction_id: faction},
      quests: QuestLog.new()
    }

  defp quest(id, objectives, state \\ 1),
    do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}

  defp shortcuts(out),
    do: for({:player, :server_quest_spell_shortcut, data} <- out, do: decode_shortcut(data))

  defp decode_shortcut(data) do
    {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    %{spell4_id: spell, reason: reason, source_id: source, add: add == 1}
  end

  defp decode_objective_update(data) do
    {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, progress, _} = PacketReader.read_uint32(r)
    {quest, index, progress}
  end

  describe "after a ClientSideInteraction step: Moodoo Voodoo (6667)" do
    test "nothing at accept; the Fetish once both collections are done; the Fear Fetish once it is built" do
      {info, out} = PlayerQuests.push(info(@exile, 8), @moodoo)
      assert QuestLog.quest_state(info.quests, @moodoo) == QuestLog.state(:accepted)
      # "Construct" is sequential behind the two VirtualCollects: no shortcut yet.
      assert shortcuts(out) == []

      {info, _} = PlayerQuests.objective_advanced(info, @moodoo, 0, 16)
      {info, out} = PlayerQuests.objective_advanced(info, @moodoo, 1, 3)

      assert [%{spell4_id: @fetish_creation, reason: 2, source_id: @construct, add: true}] =
               shortcuts(out)

      {info, out} = PlayerQuests.spell_succeeded(info, @fetish_creation, [])

      assert [
               %{spell4_id: @fetish_creation, source_id: @construct, add: false},
               %{spell4_id: @fear_fetish_mojo, reason: 2, source_id: @scare, add: true}
             ] = shortcuts(out)

      assert PlayerQuests.quest_ability?(info, @fear_fetish_mojo)
      refute PlayerQuests.quest_ability?(info, @fear_fetish)
      refute PlayerQuests.quest_ability?(info, @fetish_creation)
    end

    test "the Fetish is a ClientSideInteraction cast (Spell4Base castMethod 5)" do
      assert {:ok, spell} = Store.get(:spells, @fetish_creation)
      assert BezgelorWorld.Spell.CastMethod.of(spell) == 5
    end

    test "46291 is the Proxy of 34610 \"Fear Fetish Mojo\"; the tracker carries 34610, the parent" do
      proxies =
        for e <- Store.get_spell4_effects(@fear_fetish_mojo),
            e.effectType == 0x1A,
            do: e.dataBits00

      assert @fear_fetish in proxies

      log = QuestLog.new([quest(@moodoo, [16, 3, 1, 0])])
      assert Abilities.wanted(log) == MapSet.new([{@fear_fetish_mojo, @scare}])
    end

    test "the parent is the quest ability: it casts the effect on up to 5 targets (dataBits04)" do
      assert Abilities.tracked_spell(@fear_fetish) == @fear_fetish_mojo
      # A spell nothing proxies is its own quest ability.
      assert Abilities.tracked_spell(@fetish_creation) == @fetish_creation

      [proxy] = for e <- Store.get_spell4_effects(@fear_fetish_mojo), e.effectType == 0x1A, do: e
      assert proxy.dataBits04 == 5

      # The parent carries the caster's visual and no cast time; the child is only the effect.
      {:ok, mojo} = Store.get(:spells, @fear_fetish_mojo)
      assert mojo.cast_time == 0
      assert mojo.base_spell_id == 20_580
    end

    test "the child's SpellSuccess at Moodies credits; the fifth takes the parent off the tracker" do
      info = %{info(@exile, 8) | quests: QuestLog.new([quest(@moodoo, [16, 3, 1, 0])])}

      # A cast that hits nothing of TargetGroup 9131 doesn't count.
      {info, out} = PlayerQuests.spell_succeeded(info, @fear_fetish, [])
      assert shortcuts(out) == []
      assert Enum.at(info.quests.quests[@moodoo].objectives, 3) == 0

      {info, all} =
        Enum.reduce(1..5, {info, []}, fn _, {info, acc} ->
          {info, out} = PlayerQuests.spell_succeeded(info, @fear_fetish, [@moodie])
          {info, acc ++ out}
        end)

      assert [%{spell4_id: @fear_fetish_mojo, source_id: @scare, add: false}] = shortcuts(all)
      refute PlayerQuests.quest_ability?(info, @fear_fetish_mojo)
    end

    test "abandoning the quest takes it off" do
      info = %{info(@exile, 8) | quests: QuestLog.new([quest(@moodoo, [16, 3, 1, 0])])}
      {_info, out} = PlayerQuests.abandon(info, @moodoo)
      assert [%{spell4_id: @fear_fetish_mojo, source_id: @scare, add: false}] = shortcuts(out)
    end
  end

  describe "the Fetish in a zone" do
    setup do
      world_id = 960_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(world_id, 1)
        MemoryStore.reset(@character_id)
      end)

      {:ok, zone: {world_id, 1}}
    end

    defp fake_connection do
      test = self()

      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          end

          loop.(loop)
        end

        loop.(loop)
      end)
    end

    defp enter(zone) do
      player = %Entity{
        guid: EntityId.player(@character_id),
        type: :player,
        name: "Tester",
        level: 8,
        position: {100.0, 0.0, 100.0},
        rotation: {0.0, 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      character = %BezgelorDb.Schema.Character{
        id: @character_id,
        name: "Tester",
        class: 1,
        race: 1,
        level: 8,
        total_xp: 9000,
        faction_id: @exile
      }

      :ok = Instance.enter(zone, player, character, fake_connection())
      EntityId.player(@character_id)
    end

    defp collect(acc \\ []) do
      receive do
        {:sent, op, data} -> collect([{op, data} | acc])
      after
        1_000 -> Enum.reverse(acc)
      end
    end

    test "the answer to its window credits the step and puts the Fear Fetish on the tracker in one burst",
         %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 0, 0]))
      guid = enter(zone)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fetish_creation,
        target_id: 0,
        client_cast_id: 5
      })

      # The window waits for the client: nothing is credited before the answer.
      assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::bits>>}, 3_000
      refute_receive {:sent, :server_quest_objective_update, _}, 500

      # The client's first answer, at once: the interaction started (3). The cast lives on.
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      refute_receive {:sent, :server_spell_interrupted1, _}, 500
      refute_received {:sent, :server_quest_objective_update, _}

      # The taps emptied the bar: success (1).
      Instance.client_side_interaction(zone, guid, cast_id, 1)
      burst = collect()
      ops = Enum.map(burst, &elem(&1, 0))

      update = Enum.find_index(ops, &(&1 == :server_quest_objective_update))
      assert update != nil
      assert {@moodoo, 2, 1} = decode_objective_update(burst |> Enum.at(update) |> elem(1))

      # The new shortcut follows the objective update: a client (or bot) that reads the step as
      # done from anywhere but this burst has not seen the new quest ability yet. The finished
      # step's shortcut goes before it: the stock QuestLog redraws on the update, and a done
      # objective whose shortcut the client still holds breaks its ResizeRight (#1954).
      after_update = burst |> Enum.drop(update + 1)
      before_update = burst |> Enum.take(update)
      added = for {:server_quest_spell_shortcut, data} <- after_update, do: decode_shortcut(data)

      removed =
        for {:server_quest_spell_shortcut, data} <- before_update, do: decode_shortcut(data)

      assert [%{spell4_id: @fear_fetish_mojo, source_id: @scare, add: true}] = added
      assert [%{spell4_id: @fetish_creation, source_id: @construct, add: false}] = removed

      if ClientOracle.available?() do
        for {:server_quest_spell_shortcut, data} <- burst,
            do: assert(:ok = ClientOracle.accepts?(:server_quest_spell_shortcut, data))
      end

      # ... and the store, which the bot reads its quest log from, already says so.
      assert %{objectives: [16, 3, 1, 0]} =
               Enum.find(MemoryStore.load(@character_id), &(&1.id == @moodoo))
    end

    defp spawn_moodie(zone, dx) do
      {x, y, z} = {100.0 + dx, 0.0, 100.0}
      {:ok, guid} = Instance.spawn_creature(zone, 1, {x, y, z})

      :ok =
        Instance.update_creature(zone, guid, fn c ->
          entity =
            %{c.entity | creature_id: @moodie, health: 1000, max_health: 1000, position: {x, y, z}}
            |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

          c
          |> Map.put(:entity, entity)
          # Their spawns' faction (1017): the Fetish takes foes, and 171 is friendly to the Exile
          # caster (Spell.AoeTargets).
          |> Map.put(:spawn_def, %{faction1: 1017, faction2: 1017, entity_type: 0})
        end)

      guid
    end

    defp objective_updates(burst) do
      for {:server_quest_objective_update, data} <- burst, do: decode_objective_update(data)
    end

    test "casting the Fear Fetish Mojo near two Moodies casts the proxy on each (not on the one out of reach) and credits 2",
         %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      # (Its area is a 5 m circle, Spell4Telegraph 11182; with no ground point it is round the
      # caster. The client always sends one: the tests below.)
      moodies = [spawn_moodie(zone, 2.0), spawn_moodie(zone, 3.0), spawn_moodie(zone, 30.0)]
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 7
      })

      burst = collect()

      # The parent is the cast the client sees (its start and go packets, with the caster's visual);
      # its Proxy casts the child on each Moodie, and each child's SpellSuccess credits one.
      assert Enum.any?(burst, &match?({:server_spell_start, _}, &1))
      assert Enum.any?(burst, &match?({:server_spell_go, _}, &1))

      assert [{@moodoo, 3, 1}, {@moodoo, 3, 2}] = objective_updates(burst)
      assert %{objectives: [16, 3, 1, 2]} = Enum.find(MemoryStore.load(@character_id), &(&1.id == @moodoo))
      assert length(moodies) == 3
    end

    test "casting it with no Moodie near credits nothing", %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 7
      })

      burst = collect()
      assert objective_updates(burst) == []
      assert %{objectives: [16, 3, 1, 0]} = Enum.find(MemoryStore.load(@character_id), &(&1.id == @moodoo))
    end

    # The 2026-10-20 report: the player places the 5 m circle (Spell4TargetMechanics targetType 4),
    # the client sends the point in ClientCastObjectiveAbility, and the cast went off round the
    # player instead. The player stands at (100, 0, 100); the point is 12 m east.
    @point {112.0, 0.0, 100.0}

    test "34610 cast at a point: the two Moodies within 5 m of it count, the one beside the player doesn't",
         %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)

      [east, far_east, beside] = [
        spawn_moodie(zone, 10.0),
        spawn_moodie(zone, 14.5),
        spawn_moodie(zone, 2.0)
      ]

      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 7,
        ground_position: @point
      })

      burst = collect()

      # The cast is aimed at its field unit at the point (Spell.FieldUnit), created first.
      [%{guid: field, creature_id: 4064} | _] =
        for {:server_entity_create, bin} <- burst, do: Decode.entity_create(bin)

      [start] =
        for {:server_spell_start, bin} <- burst,
            s = Decode.start(bin),
            s.spell4_id == @fear_fetish_mojo,
            do: s

      assert start.primary_target_id == field

      # The parent's Go lists the Moodies its circle took (the Proxy's targets, up to 5) ...
      [go] =
        for {:server_spell_go, bin} <- burst,
            g = Decode.go(bin),
            g.primary_destination == @point,
            do: g

      hit = MapSet.new(go.target_ids)
      assert MapSet.subset?(MapSet.new([east, far_east]), hit)
      refute MapSet.member?(hit, beside)

      # ... and each child's SpellSuccess credits one.
      assert [{@moodoo, 3, 1}, {@moodoo, 3, 2}] = objective_updates(burst)

      assert %{objectives: [16, 3, 1, 2]} =
               Enum.find(MemoryStore.load(@character_id), &(&1.id == @moodoo))
    end

    # The client sends the Fetish's water ball (Spell4ClientMissile 6558, targetFlags 0x2) to the
    # cast's primary target (0x140545760): the field unit at the point, there whether a Moodie is
    # hit or not.
    @tag timeout: 60_000
    test "34610 at a point with no Moodie: its field unit appears, is the target the missile flies to, and goes; nothing is credited",
         %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 11,
        ground_position: @point,
        confirm_cast: true
      })

      burst = collect()
      ops = Enum.map(burst, &elem(&1, 0))

      # (The other unit created is the Moodie Fear Fetish its SummonCreature row puts there: the
      # test below.)
      [{create_bin, %{guid: field, entity_type: 10, creature_id: 4064}}] =
        for {:server_entity_create, bin} <- burst,
            created = Decode.entity_create(bin),
            created.creature_id == 4064,
            do: {bin, created}

      assert Enum.find_index(ops, &(&1 == :server_entity_create)) <
               Enum.find_index(ops, &(&1 == :server_spell_confirm_cast))

      [confirm_bin] = for {:server_spell_confirm_cast, bin} <- burst, do: bin
      confirm = Decode.confirm(confirm_bin)
      assert {confirm.primary_target_id, confirm.position} == {field, @point}

      assert %{entity: %{position: position}, spawn_def: %{field_unit: ^guid}} = Instance.get_creature(zone, field)
      assert position == @point
      assert objective_updates(burst) == []

      if ClientOracle.available?() do
        assert :ok = ClientOracle.accepts?(:server_entity_create, create_bin)
        assert :ok = ClientOracle.accepts?(:server_spell_confirm_cast, confirm_bin)
        # Where the client keeps it: ConfirmCast's struct +0x8, which 0x1405a4e60 stores at the
        # spell's +0x158, the primary target its missiles fly to.
        {:ok, %{struct: hex}} = ClientOracle.unpack(:server_spell_confirm_cast, confirm_bin)
        <<_::binary-size(8), primary::little-32, _::binary>> = Base.decode16!(hex, case: :mixed)
        assert primary == field
      end

      # It goes with its cast, after the cast's ServerSpellFinish.
      assert_receive {:sent, :server_spell_finish, _}, 15_000
      assert_receive {:sent, :server_entity_destroy, <<^field::little-32, _::bits>>}, 1_000
      assert Instance.get_creature(zone, field) == nil
      assert %{objectives: [16, 3, 1, 0]} = Enum.find(MemoryStore.load(@character_id), &(&1.id == @moodoo))
    end

    # Spell4Effects 108392, SummonCreature (0x15) aimed at the primary target: Creature2 31530
    # "Moodie Fear Fetish - Q6667", one, no distance, for 10 s (Spell.Summons).
    @fetish_prop 31_530
    @tag timeout: 60_000
    test "34610 at a point: its SummonCreature puts the Moodie Fear Fetish at the point for 10 s, then it goes",
         %{zone: zone} do
      [row] = for e <- Store.get_spell4_effects(@fear_fetish_mojo), e.effectType == 0x15, do: e
      assert {row.dataBits00, row.targetFlags, row.durationTime} == {@fetish_prop, 2, 10_000}

      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 12,
        ground_position: @point,
        confirm_cast: true
      })

      started = System.monotonic_time(:millisecond)
      burst = collect()

      [{create_bin, %{guid: fetish}}] =
        for {:server_entity_create, bin} <- burst,
            created = Decode.entity_create(bin),
            created.creature_id == @fetish_prop,
            do: {bin, created}

      # At the point (the field unit's), the player's, on the player's faction; it starts no fight.
      assert %{entity: %{position: @point}, spawn_def: %{summon: ^guid, faction1: @exile}} =
               creature = Instance.get_creature(zone, fetish)

      assert creature.script_flags.passive

      assert %{owner: ^guid, creature_id: @fetish_prop, spell4_id: @fear_fetish_mojo} =
               :sys.get_state(via(zone)).summons[fetish]

      if ClientOracle.available?(),
        do: assert(:ok = ClientOracle.accepts?(:server_entity_create, create_bin))

      # Still there before its 10 s are up; gone after.
      refute_receive {:sent, :server_entity_destroy, <<^fetish::little-32, _::bits>>}, 7_000
      assert Instance.get_creature(zone, fetish)
      assert_receive {:sent, :server_entity_destroy, <<^fetish::little-32, _::bits>>}, 6_000
      assert System.monotonic_time(:millisecond) - started >= 10_000
      assert Instance.get_creature(zone, fetish) == nil
      refute Map.has_key?(:sys.get_state(via(zone)).summons, fetish)
    end

    defp via({zone_id, instance_id}), do: Instance.via_tuple(zone_id, instance_id)

    test "34610's start (or the player's own confirm) and its circles carry the point; the client oracle accepts them",
         %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      _ = collect()

      # As QuestHandler.CastObjectiveAbility sends it: the player's own press is confirmed.
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 9,
        ground_position: @point,
        confirm_cast: true
      })

      burst = collect()
      [confirm] = for {:server_spell_confirm_cast, bin} <- burst, do: bin
      assert %{client_cast_id: 9, position: @point} = Decode.confirm(confirm)

      [{go_bin, go}] =
        for {:server_spell_go, bin} <- burst,
            g = Decode.go(bin),
            g.primary_destination == @point,
            do: {bin, g}

      assert Enum.sort(Enum.map(go.telegraphs, & &1.telegraph_id)) == [4790, 11_182]
      assert Enum.all?(go.telegraphs, &(&1.position == @point))

      if ClientOracle.available?() do
        assert :ok = ClientOracle.accepts?(:server_spell_confirm_cast, confirm)
        assert :ok = ClientOracle.accepts?(:server_spell_go, go_bin)
        # Where the client keeps it: ConfirmCast's struct +0xC (unpack 0x140094e10; 0x1405a4e60
        # copies it to the spell's +0x160, the field position).
        assert_oracle_point(:server_spell_confirm_cast, confirm, 0x0C)
      end
    end

    test "a cast of 34610 with no confirm: ServerSpellStart's FieldPosition is the point", %{
      zone: zone
    } do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @fear_fetish_mojo,
        target_id: 0,
        client_cast_id: 10,
        ground_position: @point
      })

      [{start_bin, start}] =
        for {:server_spell_start, bin} <- collect(),
            s = Decode.start(bin),
            s.spell4_id == @fear_fetish_mojo,
            do: {bin, s}

      assert start.field_position == @point

      if ClientOracle.available?() do
        assert :ok = ClientOracle.accepts?(:server_spell_start, start_bin)
        # ServerSpellStart's struct +0x1C (unpack 0x140095110; 0x1405a51a0 copies it to +0x160).
        assert_oracle_point(:server_spell_start, start_bin, 0x1C)
      end
    end

    defp assert_oracle_point(op, bin, at) do
      {:ok, %{struct: hex}} = ClientOracle.unpack(op, bin)

      <<_::binary-size(at), x::little-float-32, y::little-float-32, z::little-float-32,
        _::binary>> = Base.decode16!(hex, case: :mixed)

      assert {x, y, z} == @point, inspect(op)
    end

    # The child itself is no longer a quest ability: the client has no button for it.
    test "the Proxy child is not cast on its own", %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 1, 0]))
      guid = enter(zone)
      _moodie = spawn_moodie(zone, 2.0)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{spell4_id: @fear_fetish, target_id: 0, client_cast_id: 8})
      assert objective_updates(collect()) == []
    end

    # The Fetish's window (ClientSideInteraction 345, RapidTappingInverse) starts as it opens:
    # the client's answers are 3, then 1 (the bar emptied), or 0 (the 20 s ran out, or the
    # window went away).
    defp start_fetish(zone) do
      MemoryStore.save_quest(@character_id, quest(@moodoo, [16, 3, 0, 0]))
      guid = enter(zone)
      _ = collect()

      Instance.cast_objective_ability(zone, guid, %{spell4_id: @fetish_creation, target_id: 0, client_cast_id: 5})
      assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::bits>>}, 3_000
      {guid, cast_id}
    end

    defp assert_interrupted(cast_id, result, timeout) do
      assert_receive {:sent, :server_spell_interrupted1, data}, timeout
      assert {:ok, ^cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      assert {:ok, ^result, _} = PacketReader.read_bits(r, 9)

      if ClientOracle.available?(),
        do: assert(:ok = ClientOracle.accepts?(:server_spell_interrupted1, data))
    end

    defp assert_not_credited do
      refute_receive {:sent, :server_quest_objective_update, _}, 500
      assert %{objectives: [16, 3, 0, 0]} = Enum.find(MemoryStore.load(@character_id), &(&1.id == @moodoo))
    end

    test "3, then 0: the cast ends (ClientSideInteractionFail) and the step is not credited", %{zone: zone} do
      {guid, cast_id} = start_fetish(zone)
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      refute_receive {:sent, :server_spell_interrupted1, _}, 300

      Instance.client_side_interaction(zone, guid, cast_id, 0)
      assert_interrupted(cast_id, 0x92, 2_000)
      assert_not_credited()
    end

    test "2 (cancelled before it started): the cast ends (SpellCancelled), nothing credited", %{zone: zone} do
      {guid, cast_id} = start_fetish(zone)
      Instance.client_side_interaction(zone, guid, cast_id, 2)
      assert_interrupted(cast_id, 0x06, 2_000)
      assert_not_credited()
    end

    @tag timeout: 60_000
    test "3 and then nothing: the cast ends at the time limit (the row's 20 s and a 2 s grace)",
         %{zone: zone} do
      {guid, cast_id} = start_fetish(zone)
      Instance.client_side_interaction(zone, guid, cast_id, 3)

      refute_receive {:sent, :server_spell_interrupted1, _}, 21_000
      assert_interrupted(cast_id, 0x92, 3_000)
      assert_not_credited()

      # The client's own late 0 (its window gone with the cast) changes nothing.
      Instance.client_side_interaction(zone, guid, cast_id, 0)
      refute_receive {:sent, :server_spell_interrupted1, _}, 300
    end
  end

  describe "the same shape in two other quests" do
    # 6904 "Flamethrower" (39991, a channel) proxies 39992; 6975 "GOOP Cannon" (36528) proxies 69964.
    # Their objectives credit the child's SpellSuccess on a creature of their TargetGroup.
    test "6904: the Flamethrower is on the tracker; the proxy's hit on a creature of its group credits" do
      log = QuestLog.new([quest(6904, [1, 0])])
      assert Abilities.wanted(log) == MapSet.new([{39_991, 12_798}])
      assert Abilities.tracked_spell(39_992) == 39_991

      info = %{info(@exile, 8) | quests: log}
      {info, _} = PlayerQuests.spell_succeeded(info, 39_992, [])
      assert Enum.at(info.quests.quests[6904].objectives, 1) == 0

      {info, out} = PlayerQuests.spell_succeeded(info, 39_992, [33_157])
      assert Enum.at(info.quests.quests[6904].objectives, 1) == 1
      assert [{6904, 1, 1}] = for({:player, :server_quest_objective_update, d} <- out, do: decode_objective_update(d))
    end

    test "6975: the GOOP Cannon is on the tracker; the proxy's hit on its target credits" do
      log = QuestLog.new([quest(6975, [0, 0])])
      assert Abilities.wanted(log) == MapSet.new([{36_528, 12_855}])
      assert Abilities.tracked_spell(69_964) == 36_528

      info = %{info(@exile, 8) | quests: log}
      {info, out} = PlayerQuests.spell_succeeded(info, 69_964, [32_683])
      assert Enum.at(info.quests.quests[6975].objectives, 0) == 1
      assert [{6975, 0, 1}] = for({:player, :server_quest_objective_update, d} <- out, do: decode_objective_update(d))
    end
  end

  describe "a quest item: A Freebot Puzzle (3915)" do
    test "the Helix parts are the quest's items and cast Rebuilding Helix when used" do
      for item <- @helix_parts do
        assert Store.item_quest_activation_required(item) == @freebot
        assert Knowledge.item_use_spell(item) == @rebuild_helix
      end
    end

    test "Rebuild Helix waits for the three parts, then is on the tracker; a cast credits it and takes it off" do
      info = %{info(@exile, 10) | quests: QuestLog.new([quest(@freebot, [1, 0, 0, 0])])}
      assert Abilities.wanted(info.quests) == MapSet.new()

      info = %{info | quests: QuestLog.new([quest(@freebot, [1, 1, 1, 0])])}
      assert Abilities.wanted(info.quests) == MapSet.new([{@rebuild_helix, @rebuild}])

      {info, out} = PlayerQuests.spell_succeeded(info, @rebuild_helix, [])
      assert [%{spell4_id: @rebuild_helix, source_id: @rebuild, add: false}] = shortcuts(out)
      assert QuestLog.quest_state(info.quests, @freebot) == QuestLog.state(:achieved)
    end
  end

  describe "a sequential step: Unnatural Selection (6918)" do
    test "Feed Chick Veggie Mash is on the tracker only after the collections and the talk" do
      assert Abilities.wanted(QuestLog.new([quest(@selection, [10, 7, 1, 0, 0, 0])])) ==
               MapSet.new()

      assert Abilities.wanted(QuestLog.new([quest(@selection, [10, 10, 0, 0, 0, 0])])) ==
               MapSet.new()

      assert Abilities.wanted(QuestLog.new([quest(@selection, [10, 10, 1, 0, 0, 0])])) ==
               MapSet.new([{@veggie_mash, @feed_mash}])
    end

    test "Knowledge.waits_on/3 names the step a sequential objective waits for" do
      {:ok, info} = Info.get(@selection)

      # "Collect Spotted Splorg" (13074) stuck at 7 of 10, as in the round-1 runs.
      assert {1, %{id: 13_074}} = Knowledge.waits_on(info, [10, 7, 1, 0, 0, 0], 3)
      assert Knowledge.waits_on(info, [10, 10, 1, 0, 0, 0], 3) == nil
      # Not sequential (flags 0): waits for nothing.
      assert Knowledge.waits_on(info, [0, 0, 0, 0, 0, 0], 1) == nil
    end

    test "the Dominion character gets the quest and nothing on the tracker at accept" do
      {info, out} = PlayerQuests.push(info(@dominion, 10), @selection)
      assert QuestLog.quest_state(info.quests, @selection) == QuestLog.state(:accepted)
      assert shortcuts(out) == []
    end
  end
end
