"""The world model: server messages (the golden ones) in, state and events out."""

from __future__ import annotations

import json
import unittest
from pathlib import Path

from bezgelor_botkit import events as ev
from bezgelor_botkit import opcodes as op
from bezgelor_botkit import server_messages as sm
from bezgelor_botkit.bitstream import BitWriter, EndOfMessage
from bezgelor_botkit.state import QuestState, Stat, World

VECTORS = {v["name"]: v for v in json.loads((Path(__file__).parent / "golden/vectors.json").read_text())["server"]}


def message(name: str):
    v = VECTORS[name]
    return sm.decode(v["opcode"], bytes.fromhex(v["hex"]))


class WorldModel(unittest.TestCase):
    def setUp(self) -> None:
        self.world = World()
        for name in ("ServerChangeWorld", "ServerPlayerChanged", "ServerInstanceSettings", "ServerEntityCreate (player)"):
            self.world.apply(message(name))

    def test_entering_a_world(self) -> None:
        self.assertEqual(self.world.world_id, 426)
        me = self.world.me
        self.assertIsNotNone(me)
        self.assertEqual(me.name, "Botkitsample")
        self.assertEqual(me.position, (4110.5, -658.25, -5145.75))
        self.assertEqual((me.health, me.max_health, me.level), (1200, 1200.0, 3))
        self.assertEqual(self.world.update_interval_ms, 125)

    def test_a_creature_comes_fights_dies_and_drops_loot(self) -> None:
        events = self.world.apply(message("ServerEntityCreate (creature)"))
        self.assertIsInstance(events[0], ev.UnitAppeared)
        yeti = self.world.units[1073744451]
        self.assertEqual((yeti.creature_id, yeti.health, yeti.max_health, yeti.faction), (51126, 442, 442.0, 1208))
        self.assertEqual(self.world.nearest(lambda u: u.is_creature), yeti)

        self.world.apply(message("ServerUnitEnteredCombat"))
        self.assertTrue(yeti.in_combat)
        self.world.apply(message("ServerEntityTargetUnit"))
        self.assertEqual(yeti.target_id, self.world.guid)
        self.world.apply(message("ServerEntityHealthUpdate"))
        self.assertEqual(yeti.health, 400)
        (logged,) = self.world.apply(message("ServerCombatLog (damage)"))
        self.assertTrue(logged.entry.killed)
        (died,) = self.world.apply(message("ServerEntityDeathState"))
        self.assertIsInstance(died, ev.UnitDied)
        self.assertFalse(yeti.alive)

        self.world.apply(message("ServerEntityCreate (pinata)"))
        self.world.apply(message("ServerLootNotify"))
        self.assertEqual(set(self.world.loot), {1610612801, 1610612802})
        self.assertEqual(self.world.loot[1610612801].owner_unit_id, yeti.guid)
        (taken,) = self.world.apply(message("ServerLootGrant"))
        self.assertIsInstance(taken, ev.LootTaken)
        self.assertEqual(set(self.world.loot), {1610612802})

        (gone,) = self.world.apply(message("ServerEntityDestroy"))
        self.assertIs(gone.unit, yeti)
        self.assertNotIn(yeti.guid, self.world.units)

    def test_door_placement_and_stand_state_follow_the_visible_unit(self) -> None:
        update = message("ServerEntityStandState")
        self.assertEqual(self.world.apply(update), [])
        appeared, = self.world.apply(message("ServerEntityCreate (door)"))
        door = appeared.unit
        self.assertEqual(door.model["active_prop_id"], 884629)
        self.assertEqual(door.stats[Stat.STAND_STATE], 3)
        changed, = self.world.apply(update)
        self.assertEqual((changed.guid, changed.stat, changed.value), (door.guid, Stat.STAND_STATE, 4))
        self.assertEqual(door.stats[Stat.STAND_STATE], 4)
        self.assertNotIn(Stat.STAND_STATE, self.world.me.stats)
        raw = BitWriter().u32(door.guid).bits(3, 4).bits(16383, 14).to_bytes()
        close = sm.decode(op.ServerEntityStandState, raw)
        self.assertEqual(close.emote_id, 16383)
        self.world.apply(close)
        self.assertEqual(door.stats[Stat.STAND_STATE], 3)
        self.world.apply(sm.ServerEntityDestroy(door.guid))
        self.assertEqual(self.world.apply(update), [])
        self.assertNotIn(door.guid, self.world.units)
        with self.assertRaises(EndOfMessage):
            sm.decode(op.ServerEntityStandState, raw[:-1])

    def test_movement_updates_positions(self) -> None:
        self.world.apply(message("ServerEntityCreate (creature)"))
        (moved,) = self.world.apply(message("ServerEntityCommand"))
        self.assertEqual(moved.position, (10.5, 20.25, 30.75))
        self.assertEqual(self.world.units[1073744451].rotation, (0.25, 0.0, 0.0))

    def test_quests(self) -> None:
        self.world.apply(message("ServerQuestInit"))
        self.assertEqual(self.world.completed_quests, {100, 101})
        self.assertEqual(self.world.quests[3480].objectives, [1, 0])
        (change,) = self.world.apply(message("ServerQuestObjectiveUpdate"))
        self.assertEqual((change.quest_id, change.objective_index, change.progress), (3480, 1, 4))
        self.assertEqual(self.world.quests[3480].objectives, [1, 4])
        (state,) = self.world.apply(message("ServerQuestStateChange"))
        self.assertEqual(state.state, QuestState.ACCEPTED)

    def test_abilities_and_action_set(self) -> None:
        self.world.apply(message("ServerItemAdd"))
        self.world.apply(message("ServerActionSet"))
        self.assertEqual(self.world.action_set, {0: 18309, 1: 37968})
        self.assertEqual(self.world.bag_index_of(18309), 3)
        self.assertIsNone(self.world.bag_index_of(37968))

    def test_a_new_world_forgets_the_old_units(self) -> None:
        self.world.apply(message("ServerEntityCreate (creature)"))
        self.world.apply(message("ServerChangeWorld"))
        self.assertEqual(self.world.units, {})


if __name__ == "__main__":
    unittest.main()
