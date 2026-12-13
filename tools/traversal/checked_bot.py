"""Opt-in, geometry-checked Bot Kit walks for the two build 16042 test areas."""

import asyncio
import math
from pathlib import Path

from botkit_walk import _OfflineBot
from check_walk import LOWER, UPPER, WORLD, load
from door_check import IDENTITY, MESH
from mine import corridor
from walk import Scene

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

    async def plan(self, scene, target, speed, within):
        await self._walk(target, speed, within, pace=False)
        if self.frames:
            result = await asyncio.to_thread(scene.check, self.positions)
            if result.status != "clear":
                raise WalkRejected(f"{result.reason} at {result.position} (source {result.source})", result)


class CheckedBot(Bot):
    """Preload one area before login. Only move_to and the walking part of move_near are checked."""

    def __init__(self, host="127.0.0.1", *, index, world_id, **options):
        super().__init__(host, **options)
        self._area = world_id
        if world_id == WORLD:
            self._scenes = (Scene(*load(Path(index)), LOWER, UPPER),)
        elif world_id == IDENTITY["world_id"]:
            self._scenes = corridor(Path(index))
        else:
            raise ValueError("only the upper Exo-Lab and the Explorer Door crossing are modeled")
        self._control = None
        self._uncertain = False
        self._motion = self._door_changes = 0
        self._watched = None

    def _publish(self, event):
        # Notice invalidations even if a second update restores the original value
        # before the walk task wakes up. A fresh world clears the old unit table.
        if isinstance(event, ev.WorldChanged):
            self._uncertain = False
            self._control = None
            self._watched = None
            self._motion += 1
        elif isinstance(event, ev.MessageReceived):
            code = event.opcode
            if code in (op.ServerMovementControlRemove, op.ServerLoadingScreen, op.ServerMovementControl):
                self._control = getattr(event.decoded, "unit_id", 0)
                self._motion += 1
            if event.decoded is None and (code in _MOVEMENT or (self._area != WORLD and code in _PLACEMENT)):
                self._uncertain = True
        elif isinstance(event, (ev.UnitMoved, ev.UnitDied)) and event.guid == self.world.guid:
            self._motion += 1
        elif (isinstance(event, ev.VitalsChanged) and event.stat == Stat.STAND_STATE
              and self._watched is not None):
            guid, state = self._watched
            if event.guid == guid and event.value != state:
                self._door_changes += 1
        super()._publish(event)

    def _scene(self):
        if self._area == WORLD:
            return self._scenes[0], None
        matches = [u for u in self.world.units.values()
                   if u.model.get("active_prop_id") == IDENTITY["active_prop_id"]]
        if len(matches) != 1:
            raise WalkRejected("expected exactly one visible Explorer Door")
        door = matches[0]
        state = door.stats.get(Stat.STAND_STATE)
        if (door.entity_type != EntityType.DOOR or door.creature_id != IDENTITY["creature_id"]
                or state not in MESH):
            raise WalkRejected("unknown Explorer Door identity or state")
        return self._scenes[MESH[state]], door

    async def _walk(self, target, speed, within):
        me, conn = self.world.me, self._conn
        if me is None:
            raise WalkRejected("no player in view")
        expected = me.position
        motion, changes = self._motion, self._door_changes
        interval = self.world.update_interval_ms

        def current():
            return (self.in_world and self._conn is conn and conn is not None
                    and self.world.world_id == self._area and self.world.me is me and me.alive
                    and me.is_player and self._control == me.guid and self._motion == motion
                    and me.position == expected and not self._uncertain)

        if not current():
            raise WalkRejected("no reliable player position or control in the selected world")
        target = tuple(target)
        if (len(target) != 3 or not all(math.isfinite(x) and abs(x) <= 3.4e38
                                        for x in (*expected, *target, speed, within))
                or speed <= 0 or within < 0):
            raise ValueError("expected finite XYZ, positive speed and nonnegative arrival radius")

        scene, door = self._scene()
        if door is not None:
            self._watched = (door.guid, door.stats[Stat.STAND_STATE])
        preview = _Preview(self._area, expected, interval)
        await preview.plan(scene, target, speed, within)

        def check():
            if not current() or self.world.update_interval_ms != interval:
                raise WalkRejected("player, control or world changed during walk")
            active, visible = self._scene()
            if changes != self._door_changes or active is not scene or visible is not door:
                raise WalkRejected("Explorer Door changed during walk")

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
