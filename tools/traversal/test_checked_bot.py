"""Can the live Bot Kit sender be stopped before an unverified position goes on the wire?"""

import asyncio
import math
import os
import unittest
from unittest.mock import Mock, patch

from checked_bot import CheckedBot, WalkRejected
from botkit_walk import _OfflineBot
from mine import CHAMBER_SIDE, MINE_SIDE
from walk import Result

from bezgelor_botkit import BotError, EntityType, Stat, Unit, events as ev, opcodes as op, server_messages as sm
from bezgelor_botkit.connection import GameConnection


class Capture:
    """Same decoder as the offline walk, recording only frames accepted for writing."""

    def __init__(self, start):
        self.recorder = _OfflineBot(51, start)
        self.positions = self.recorder.positions
        self.written = asyncio.Event()
        self.on_send = None

    async def send(self, message, *, before_write, on_written=None):
        before_write()
        await self.recorder.send(message)
        if on_written:
            on_written()
        self.written.set()
        if self.on_send:
            self.on_send()


def place(bot, start, state=4):
    bot.world.world_id = bot._area
    bot.in_world = True
    bot.world.guid = 1
    bot.world.units[1] = Unit(1, EntityType.PLAYER, position=start)
    bot._publish(ev.MessageReceived(op.ServerMovementControl, "", b"", sm.ServerMovementControl(1, True, 1)))
    if state is not None:
        bot.world.units[2] = Unit(2, EntityType.DOOR, 17462, model={"active_prop_id": 884629},
                                  stats={Stat.STAND_STATE: state})
    bot._conn = Capture(start)
    return bot._conn


class GuardTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.shut, self.open = Mock(), Mock()
        self.shut.check.return_value = Result("blocked", "body", 0, CHAMBER_SIDE, 884629)
        self.open.check.return_value = Result("clear", "static geometry", 0, MINE_SIDE)
        def check(world_id, positions, *, states, watched):
            self.assertEqual(world_id, 51)
            state = states.get(884629)
            if state not in (3, 4):
                return Result("unknown", "unresolved collision state", 0, CHAMBER_SIDE)
            watched.add(884629)
            return (self.open if state == 4 else self.shut).check(positions)

        with patch("checked_bot.WorldGeometry") as loader:
            loader.return_value.check.side_effect = check
            self.bot = CheckedBot(index="test.index", world_id=51)
        self.wire = place(self.bot, CHAMBER_SIDE)
        self.door = self.bot.world.units[2]

    def state(self, state):
        for event in self.bot.world.apply(sm.ServerEntityStandState(2, state, 0)):
            self.bot._publish(event)

    async def test_blocked_unknown_and_move_near_have_no_side_effects(self):
        self.state(3)
        with self.assertRaises(WalkRejected) as caught:
            await self.bot.move_to(MINE_SIDE)
        self.assertEqual(caught.exception.result.source, 884629)
        self.state(4)
        self.open.check.return_value = Result("unknown", "outside mine crossing", 0, MINE_SIDE)
        self.bot.world.units[3] = Unit(3, EntityType.NON_PLAYER, position=MINE_SIDE)
        with self.assertRaisesRegex(WalkRejected, "unknown"):
            await self.bot.move_near(3)
        self.assertEqual(self.wire.positions, [CHAMBER_SIDE])
        self.assertEqual(self.bot.me.rotation, (0, 0, 0))
        self.assertEqual(self.bot.me.position, CHAMBER_SIDE)

    async def test_wire_trace_matches_preview_with_nondefault_speed_interval_and_radius(self):
        self.bot.world.update_interval_ms = 60
        self.wire.on_send = lambda: self.state(4)  # another lever pull renews the timer
        final = await self.bot.move_to(MINE_SIDE, speed=110, within=6)
        self.assertEqual(self.wire.positions, self.open.check.call_args.args[0])
        self.assertEqual(len(self.wire.positions), 4)
        self.assertEqual(self.wire.positions[-2:], [final, final])
        self.assertTrue(5 < math.dist(final, MINE_SIDE) <= 6)

    async def test_unreliable_door_or_world_never_guesses(self):
        for field, value in (("entity_type", EntityType.PLAYER),
                             ("stats", {}), ("stats", {12: 5}), ("model", {})):
            with patch.object(self.door, field, value), self.assertRaises(WalkRejected):
                await self.bot.move_to(MINE_SIDE)
        with patch.dict(self.bot.world.units, {3: self.door}), self.assertRaises(WalkRejected):
            await self.bot.move_to(MINE_SIDE)
        self.bot.world.world_id = 426
        with self.assertRaises(WalkRejected):
            await self.bot.move_to(MINE_SIDE)
        self.bot.world.world_id = 51
        self.bot._publish(ev.MessageReceived(op.ServerEntityStandState, "", b""))
        with self.assertRaises(WalkRejected):
            await self.bot.move_to(MINE_SIDE)
        self.assertEqual(self.wire.positions, [CHAMBER_SIDE])

    async def test_door_closes_and_reopens_between_packets(self):
        self.wire.on_send = lambda: (self.state(3), self.state(4))
        with self.assertRaisesRegex(WalkRejected, "Door changed"):
            await self.bot.move_to(MINE_SIDE)
        self.assertEqual(len(self.wire.positions), 3)
        self.assertEqual(self.wire.positions[-1], self.wire.positions[-2])

    async def test_other_doors_do_not_interrupt_the_active_crossing(self):
        self.bot.world.units[7] = Unit(7, EntityType.DOOR, model={"active_prop_id": 77},
                                       stats={Stat.STAND_STATE: 4})

        def close_other():
            for event in self.bot.world.apply(sm.ServerEntityStandState(7, 3, 0)):
                self.bot._publish(event)

        self.wire.on_send = close_other
        final = await self.bot.move_to(MINE_SIDE, speed=150)
        self.assertEqual(self.wire.positions[-2:], [final, final])

    async def test_timeout_during_drain_stops_at_the_written_position(self):
        send = self.wire.send

        async def slow(message, **kwargs):
            await send(message, **kwargs)
            if len(self.wire.positions) == 2:
                await asyncio.Event().wait()

        self.wire.send = slow
        with self.assertRaisesRegex(BotError, "did not reach"):
            await self.bot.move_to(MINE_SIDE, timeout=.3)
        self.assertEqual(self.wire.positions, [CHAMBER_SIDE, self.bot.me.position, self.bot.me.position])

    async def test_preview_cannot_survive_an_update_or_missing_control(self):
        self.bot._control = None
        with self.assertRaises(WalkRejected):
            await self.bot.move_to(MINE_SIDE)
        self.bot._control = 1
        entered, resume = asyncio.Event(), asyncio.Event()

        async def pause(check, *args, **kwargs):
            entered.set()
            await resume.wait()
            return check(*args, **kwargs)

        with patch("checked_bot.asyncio.to_thread", pause):
            walk = asyncio.create_task(self.bot.move_to(MINE_SIDE))
            await asyncio.wait_for(entered.wait(), 2)
            self.state(3)
            resume.set()
            with self.assertRaises(WalkRejected):
                await walk
        self.assertEqual(self.wire.positions, [CHAMBER_SIDE])

    async def test_socket_still_stalled_during_timeout_cleanup(self):
        send = self.wire.send

        async def stalled(message, **kwargs):
            await send(message, **kwargs)
            await asyncio.Event().wait()

        self.wire.send = stalled
        with patch("checked_bot._STOP_TIMEOUT", .05), self.assertRaisesRegex(BotError, "did not reach"):
            await asyncio.wait_for(self.bot.move_to(MINE_SIDE, timeout=.3), 2)
        self.assertEqual(len(self.wire.positions), 3)
        self.wire.send = send
        with self.assertRaises(WalkRejected):
            await self.bot.move_to(MINE_SIDE)
        self.assertEqual(len(self.wire.positions), 3)

    async def test_failed_write_cannot_advance_the_player(self):
        writer = Mock()
        writer.write.side_effect = ConnectionError("test disconnect")
        self.bot._conn = GameConnection(None, writer, world=True)
        with self.assertRaises(ConnectionError):
            await self.bot.move_to(MINE_SIDE)
        writer.write.assert_called_once()
        self.assertEqual(self.bot.me.position, CHAMBER_SIDE)

    async def test_failed_stationary_stop_blocks_further_walks(self):
        send = self.wire.send

        async def fail_stop(message, **kwargs):
            if "on_written" not in kwargs:
                raise ConnectionError("test stop failure")
            await send(message, **kwargs)

        self.wire.send = fail_stop
        with self.assertRaises(ConnectionError):
            await self.bot.move_to(MINE_SIDE, speed=150)
        self.wire.send = send
        with self.assertRaises(WalkRejected):
            await self.bot.move_to(CHAMBER_SIDE)
        self.assertEqual(len(self.wire.positions), 2)

    async def test_queued_step_rechecks_door_under_socket_lock(self):
        writer = Mock()
        conn = self.bot._conn = GameConnection(None, writer, world=True)
        entered = asyncio.Event()
        original = conn.send

        async def queue(*args, **kwargs):
            entered.set()
            await original(*args, **kwargs)

        conn.send = queue
        async with conn._send_lock:
            walk = asyncio.create_task(self.bot.move_to(MINE_SIDE))
            await asyncio.wait_for(entered.wait(), 2)
            self.state(3)
        with self.assertRaises(WalkRejected):
            await walk
        writer.write.assert_not_called()
        self.assertEqual(self.bot.me.position, CHAMBER_SIDE)

    async def test_correction_death_control_change_and_unload_do_not_send_stale_stop(self):
        bot = self.bot
        for change in (lambda: setattr(bot.me, "position", (4, 5, 6)),
                       lambda: setattr(bot.me, "dead", True),
                       lambda: bot.world.units.clear(),
                       lambda: bot._publish(ev.MessageReceived(op.ServerMovementControlRemove, "", b""))):
            wire = place(bot, CHAMBER_SIDE)
            wire.on_send = change
            with self.assertRaises(WalkRejected):
                await bot.move_to(MINE_SIDE)
            self.assertEqual(len(wire.positions), 2)

    async def test_stop_and_invalid_or_excessive_walks(self):
        for speed in (0, -1, float("nan")):
            with self.assertRaises(ValueError):
                await self.bot.move_to(MINE_SIDE, speed=speed)
        with patch("checked_bot._MAX_STEPS", 5), self.assertRaisesRegex(WalkRejected, "limit"):
            await self.bot.move_to(MINE_SIDE, speed=0.01)
        self.assertEqual(self.wire.positions, [CHAMBER_SIDE])
        walk = asyncio.create_task(self.bot.move_to(MINE_SIDE))
        await asyncio.wait_for(self.wire.written.wait(), 2)
        await self.bot.stop()
        final = await walk
        self.assertEqual(self.wire.positions, [CHAMBER_SIDE, final, final])


@unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "needs build 16042")
class InstalledGuardTest(unittest.IsolatedAsyncioTestCase):
    async def test_lab_control_and_wall(self):
        bot = await asyncio.to_thread(CheckedBot, index=os.environ["WILDSTAR_CLIENT_INDEX"], world_id=2173)
        self.addCleanup(bot._geometry.close)
        wire = place(bot, (0, -151.9, -168), None)
        with self.assertRaises(WalkRejected) as caught:
            await bot.move_to((0, -151.9, -160))
        self.assertEqual(caught.exception.result.source >> 32, 4911)
        self.assertFalse(wire.written.is_set())
        wire = place(bot, (-30, -151.9, -168), None)
        await bot.move_to((-30, -151.9, -160), within=.01)
        self.assertEqual(wire.positions[-1][2], -160)

    async def test_mine_in_both_states_and_directions(self):
        bot = await asyncio.to_thread(CheckedBot, index=os.environ["WILDSTAR_CLIENT_INDEX"], world_id=51)
        self.addCleanup(bot._geometry.close)
        for a, b in ((CHAMBER_SIDE, MINE_SIDE), (MINE_SIDE, CHAMBER_SIDE)):
            wire = place(bot, a, 3)
            with self.assertRaises(WalkRejected) as caught:
                await bot.move_to(b, within=.01)
            self.assertEqual(caught.exception.result.source, 884629)
            self.assertFalse(wire.written.is_set())
            bot.world.apply(sm.ServerEntityStandState(2, 4, 0))
            await bot.move_to(b, speed=75, within=.01)
            self.assertLess(math.dist(wire.positions[-1], b), .001)

    async def test_unpinned_bot_follows_the_world_without_a_named_route(self):
        bot = await asyncio.to_thread(CheckedBot, index=os.environ["WILDSTAR_CLIENT_INDEX"])
        self.addCleanup(bot._geometry.close)
        wire = place(bot, (510, -853.125, 2), None)
        bot.world.world_id = 3335
        await bot.move_to((514, -852.75, 2), within=.01, speed=35)
        self.assertEqual(wire.positions[-1][0], 514)
        wire = place(bot, (-184, -1015.25, -1326), None)
        bot.world.world_id = 22
        with self.assertRaises(WalkRejected) as caught:
            await bot.move_to((-176, -1014.625, -1326))
        self.assertEqual(caught.exception.result.source, 4470956)
        self.assertFalse(wire.written.is_set())
