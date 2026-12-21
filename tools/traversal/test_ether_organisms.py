"""Evil from the Ether: where the Tethered Organisms stand, against the client's own map.

Needs the client's archive, like the other installed-world checks:

    WILDSTAR_CLIENT_INDEX=<install>/Patch/ClientData.index python3 -m unittest test_ether_organisms
"""

import json
import os
from pathlib import Path
import unittest

from walk import Body
from world_geometry import WorldGeometry

INSTANCE = (Path(__file__).resolve().parents[2]
            / "apps/bezgelor_data/priv/data/instances/evil-from-the-ether.json")
CLEARANCE = 1.0


@unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "needs build 16042")
class EtherOrganismsTest(unittest.TestCase):
    def test_every_organism_stands_on_the_floor_clear_of_walls_and_props(self):
        spawns = [s for s in json.loads(INSTANCE.read_text())["spawns"]
                  if s["name"].startswith("Tethered Organism")]
        self.assertEqual(len(spawns), 15)
        with WorldGeometry(os.environ["WILDSTAR_CLIENT_INDEX"]) as geometry:
            for spawn in spawns:
                x, y, z = spawn["position"]
                # A body with the clearance as its radius, moved a hand's width where it stands.
                result = geometry.check(3404, [(x - .05, y, z), (x + .05, y, z)],
                                        body=Body(radius=CLEARANCE))
                with self.subTest(spawn=spawn["id"]):
                    self.assertEqual(result.status, "clear", result)


if __name__ == "__main__":
    unittest.main()
