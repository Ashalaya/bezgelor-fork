"""Opt-in Bot Kit walks checked against the connected world's client geometry."""

import asyncio
import math

from botkit_walk import _OfflineBot
from world_geometry import WorldGeometry

from bezgelor_botkit import Bot, BotError, EntityType, Stat
from bezgelor_botkit import client_messages as cm, events as ev, opcodes as op
from bezgelor_botkit.entity_commands import Cmd, EntityCommand, rotation_of

_MAX_STEPS = 4096
_STOP_TIMEOUT = 1.0
_MOVEMENT = {op.ServerChangeWorld, op.ServerPlayerChanged, op.ServerMovementControl,
             op.ServerEntityCommand, op.ServerEntityDeathState, op.ServerEntityDestroy,
             op.ServerEntityHealthUpdate, op.ServerPlayerHealthUpdate}
_PLACEMENT = {op.ServerEntityCreate, op.ServerEntityStandState,
              op.ServerEntityStatUpdateInteger, op.ServerEntityStatUpdateFloat}


class WalkRejected(BotError):
    """A blocked or unverified walk. A geometry failure carries its first failing sample."""

    def __init__(self, reason, result=None):
        self.result = result
        self.status = result.status if result else "unknown"
        super().__init__(f"{self.status}: {reason}")


class _Preview(_OfflineBot):
    """Keep the exact commands whose encoded positions the offline recorder reads back."""

    def __init__(self, world_id, start, interval):
        super().__init__(world_id, start)
        self.world.update_interval_ms = interval
        self.frames = []

    async def _send_movement(self, commands):
        if len(self.frames) >= _MAX_STEPS + 1:  # plus a stationary stop
            raise WalkRejected("walk exceeds the preview limit")
        await super()._send_movement(commands)
        self.frames.append(commands)

    async def plan(self, geometry, target, speed, within, states, watched):
        await self._walk(target, speed, within, pace=False)
        if self.frames:
            result = await asyncio.to_thread(geometry.check, self.world.world_id, self.positions,
                                             states=states, watched=watched)
            if result.status != "clear":
                detail = result.reason
                if result.position is not None:
                    detail += f" at {result.position} (source {result.source})"
                raise WalkRejected(detail, result)


class CheckedBot(Bot):
    """Use the current world, optionally restricting walks to one specified world."""

    def __init__(self, host="127.0.0.1", *, index, world_id=None, **options):
        super().__init__(host, **options)
        self._area = world_id
        self._geometry = WorldGeometry(index)
        self._control = None
        self._uncertain = False
        self._motion = 0
        self._watched = {}
        self._changed = set()

    async def close(self):
        try:
            await super().close()
        finally:
            await asyncio.to_thread(self._geometry.close)

    def _publish(self, event):
        # Notice invalidations even if a second update restores the original value
        # before the walk task wakes up. A fresh world clears the old unit table.
        if isinstance(event, ev.WorldChanged):
            self._uncertain = False
            self._control = None
            self._watched.clear()
            self._changed.clear()
            self._motion += 1
        elif isinstance(event, ev.MessageReceived):
            code = event.opcode
            if code in (op.ServerMovementControlRemove, op.ServerLoadingScreen, op.ServerMovementControl):
                self._control = getattr(event.decoded, "unit_id", 0)
                self._motion += 1
            if event.decoded is None and (code in _MOVEMENT or code in _PLACEMENT):
                self._uncertain = True
        elif isinstance(event, (ev.UnitMoved, ev.UnitDied)) and event.guid == self.world.guid:
            self._motion += 1
        elif (isinstance(event, ev.VitalsChanged) and event.stat == Stat.STAND_STATE
              and event.guid in self._watched):
            uid, state = self._watched[event.guid]
            if event.value != state:
                self._changed.add(uid)
        super()._publish(event)

    def _doors(self):
        # Resolve a placement only when bound to exactly one visible door.
        bindings = {}
        for unit in self.world.units.values():
            uid = unit.model.get("active_prop_id")
            if uid:
                if uid in bindings or unit.entity_type != EntityType.DOOR:
                    bindings[uid] = None
                else:
                    bindings[uid] = (unit, unit.stats.get(Stat.STAND_STATE))
        return {uid: item for uid, item in bindings.items() if item is not None}

    async def _walk(self, target, speed, within):
        me, conn = self.world.me, self._conn
        if me is None:
            raise WalkRejected("no player in view")
        expected = me.position
        motion, world = self._motion, self.world.world_id
        interval = self.world.update_interval_ms

        def current():
            return (self.in_world and self._conn is conn and conn is not None
                    and world and self.world.world_id == world and self._area in (None, world)
                    and self.world.me is me and me.alive
                    and me.is_player and self._control == me.guid and self._motion == motion
                    and me.position == expected and not self._uncertain)

        if not current():
            raise WalkRejected("no reliable player position or control in the selected world")
        target = tuple(target)
        if (len(target) != 3 or not all(math.isfinite(x) and abs(x) <= 3.4e38
                                        for x in (*expected, *target, speed, within))
                or speed <= 0 or within < 0):
            raise ValueError("expected finite XYZ, positive speed and nonnegative arrival radius")

        doors = self._doors()
        self._watched = {u.guid: (uid, state) for uid, (u, state) in doors.items()}
        self._changed.clear()
        watched = set()
        preview = _Preview(world, expected, interval)
        await preview.plan(self._geometry, target, speed, within,
                           {uid: state for uid, (_, state) in doors.items()}, watched)

        def check():
            if not current() or self.world.update_interval_ms != interval:
                raise WalkRejected("player, control or world changed during walk")
            if watched:
                visible = self._doors()
                for uid in watched:
                    unit, state = visible.get(uid, (None, None))
                    if uid in self._changed or unit is not doors[uid][0] or state != doors[uid][1]:
                        raise WalkRejected(f"Door changed during walk (prop {uid})")

        check()
        moved = False
        try:
            # The last preview frame is the stop. On an interruption stop at
            # the last sent position, never at the planned destination.
            for commands, position in zip(preview.frames[:-1], preview.positions[1:]):
                def advance():
                    nonlocal expected, moved
                    moved = True
                    expected = me.position = position
                    me.rotation = rotation_of(commands) or me.rotation

                await conn.send(cm.entity_command(self._client_time(), commands),
                                before_write=check, on_written=advance)
                await asyncio.sleep(max(interval, 50) / 1000)
                check()
        except OSError:
            self._uncertain = True
            raise
        finally:
            if moved and current():
                def stationary():
                    if not current():
                        raise WalkRejected("cannot stop at a stale position")

                stop = [EntityCommand(Cmd.SET_POSITION, {"vector": expected}),
                        EntityCommand(Cmd.SET_VELOCITY, {"vector": (0.0, 0.0, 0.0)})]
                try:
                    async with asyncio.timeout(_STOP_TIMEOUT):
                        await conn.send(cm.entity_command(self._client_time(), stop), before_write=stationary)
                except TimeoutError:
                    self._uncertain = True
                    # Preserve stop() and the caller's original cancellation or timeout.
                    if not asyncio.current_task().cancelling():
                        raise WalkRejected("stationary stop timed out") from None
                except (OSError, asyncio.CancelledError):
                    self._uncertain = True
                    raise
        check()
        return me.position
