"""Run Bot Kit's ordinary move_to offline and capture its encoded positions."""

import asyncio
import math
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "botkit"))
from bezgelor_botkit import Bot, EntityType, Unit
from bezgelor_botkit.bitstream import BitReader
from bezgelor_botkit.entity_commands import Cmd, read_command
from bezgelor_botkit.opcodes import ClientEntityCommand


class _OfflineBot(Bot):
    """Keep the movement generator and message writer. Replace only the transport."""

    def __init__(self, world_id, start):
        super().__init__()
        self.world.world_id = world_id
        self.world.guid = 1
        self.world.units[1] = Unit(1, EntityType.PLAYER, position=start)
        self.positions = [start]

    async def send(self, message):
        opcode, payload = message
        if opcode != ClientEntityCommand:
            raise ValueError("unexpected non-movement message")
        reader = BitReader(payload)
        reader.u32()  # client time
        commands = [read_command(reader) for _ in range(reader.u32())]
        positions = [c.fields["vector"] for c in commands if c.command == Cmd.SET_POSITION]
        if len(positions) != 1 or any(c.command not in (Cmd.SET_POSITION, Cmd.SET_ROTATION, Cmd.SET_VELOCITY)
                                      for c in commands):
            raise ValueError("expected one walking position per message")
        self.positions.append(positions[0])


async def walk(world_id, start, targets):
    """Return the starting point and each SetPosition, including the stop message."""
    bot = _OfflineBot(world_id, tuple(start))
    for target in targets:
        before = len(bot.positions)
        # Ask for a 1 cm arrival radius and allow 1 mm for the float32 wire round trip.
        await bot.move_to(tuple(target), within=0.01)
        if len(bot.positions) == before or math.dist(bot.positions[-1], target) > 0.011:
            raise ValueError("Bot Kit did not produce a complete walking leg")
    return bot.positions


def simulate(world_id, start, targets):
    return asyncio.run(walk(world_id, start, targets))
