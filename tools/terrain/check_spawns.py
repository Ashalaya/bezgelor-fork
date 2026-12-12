#!/usr/bin/env python3
"""How far each creature spawn of a map is above the terrain (validation of the
terrain files and of the airborne-spawn rule in BezgelorWorld.Zone.CorpseFall).

Usage: python3 -I tools/terrain/check_spawns.py <terrain dir> <Map> [creature id ...]
"""
import collections
import glob
import json
import math
import os
import struct
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(REPO, 'apps', 'bezgelor_data', 'priv', 'data')


class Terrain:
    def __init__(self, path):
        self.f = open(path, 'rb')
        assert self.f.read(4) == b'BZTR'

    def _u32(self, off):
        self.f.seek(off)
        return struct.unpack('<I', self.f.read(4))[0]

    def height(self, x, z):
        tx, tz = x + 64 * 512, z + 64 * 512
        gx, gz = int(tx // 512), int(tz // 512)
        if not (0 <= gx < 128 and 0 <= gz < 128):
            return None
        g = self._u32(8 + (gz * 128 + gx) * 4)
        if not g:
            return None
        cx, cz = int(tx // 32) & 15, int(tz // 32) & 15
        c = self._u32(g + (cz * 16 + cx) * 4)
        if not c:
            return None
        self.f.seek(c)
        h = struct.unpack('<289H', self.f.read(578))

        def v(ix, iz):
            return (h[iz * 17 + ix] & 0x7FFF) / 8.0 - 2048.0  # top bit: a flag
        vx, vz = int(math.floor(tx / 2)), int(math.floor(tz / 2))
        lx, lz = vx & 15, vz & 15
        sx, sz = tx / 2 - vx, tz / 2 - vz
        p1, p2 = v(lx + 1, lz), v(lx, lz + 1)
        if sx + sz < 1:
            p0 = v(lx, lz)
            return p0 + (p1 - p0) * sx + (p2 - p0) * sz
        p3 = v(lx + 1, lz + 1)
        return p3 + (p1 - p3) * (1 - sz) + (p2 - p3) * (1 - sx)


def main():
    tdir, map_name = sys.argv[1], sys.argv[2]
    only = {int(a) for a in sys.argv[3:]}
    t = Terrain(os.path.join(tdir, map_name + '.bzt'))
    worlds = json.load(open(os.path.join(DATA, 'World.json')))
    rows = worlds if isinstance(worlds, list) else next(v for v in worlds.values() if isinstance(v, list))
    ids = {r['ID'] for r in rows if (r.get('assetPath') or '').replace('\\', '/').split('/')[-1] == map_name}
    texts = json.load(open(os.path.join(DATA, 'texts.json')))
    texts = texts.get('texts', texts)
    cre = {}
    for f in glob.glob(os.path.join(DATA, 'creatures_part*.json')):
        for r in json.load(open(f))['creature2']:
            cre[r['ID']] = r
    spawns = json.load(open(os.path.join(DATA, 'creature_spawns.json')))
    diffs = []
    for z in spawns['zone_spawns']:
        if z['world_id'] not in ids:
            continue
        for s in z['creature_spawns']:
            x, y, zz = s['position']
            h = t.height(x, zz)
            if h is None:
                continue
            c = cre.get(s['creature_id'], {})
            name = texts.get(str(c.get('localizedTextIdName')), '?')
            diffs.append((y - h, s['creature_id'], name, c.get('flags', 0), z['world_id']))
    if only:
        for d in diffs:
            if d[1] in only:
                print('%7.2f m above  %s %s flags=%#x world %s' % d)
        return
    buckets = collections.Counter()
    for d in diffs:
        dy = d[0]
        b = '< -2' if dy < -2 else '-2..-0.5' if dy < -0.5 else '-0.5..0.5' if dy <= 0.5 else '0.5..2' if dy <= 2 \
            else '2..5' if dy <= 5 else '> 5'
        buckets[b] += 1
    print(len(diffs), 'spawns with terrain:', dict(buckets))
    high = [d for d in diffs if d[0] > 3]
    print('more than 3 m above:', len(high))
    names = collections.Counter(d[2] for d in high)
    print(names.most_common(60))
    print('flag 0x1000 among > 3 m:', sum(1 for d in high if d[3] & 0x1000),
          'among <= 0.5 m:', sum(1 for d in diffs if abs(d[0]) <= 0.5 and d[3] & 0x1000),
          'of', sum(1 for d in diffs if abs(d[0]) <= 0.5))


if __name__ == '__main__':
    main()
