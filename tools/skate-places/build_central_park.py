#!/usr/bin/env python3
"""Central Park for Duck skate, from the same real data Kith walks on.

Writes StudioKit/Sources/StudioKit/Resources/SkatePlaces/central-park.json:

  - the ground: USGS 3DEP 1 m elevation (lidar-derived, public domain), as a
    2 m grid over the stretch from Bethesda Terrace to Belvedere Castle,
    from the 3DEP ImageServer in one request;
  - what covers it: OpenStreetMap (c) OpenStreetMap contributors, ODbL,
    rasterised onto the same grid (lawn, water, wood, paths, rock, buildings);
  - the trees OSM maps one by one, plus trees scattered through the mapped
    woods (marked so: OSM maps the woods, not each tree in them);
  - the buildings in the box with their heights, and the skyline beyond from
    Kith's scene (also OSM);
  - Kith's walking route, so courses can start where people actually walk.

Everything is metres east and north of Bethesda Fountain (40.7743616,
-73.9705919), Kith's origin. The downloads are cached in cache/, so a rebuild
is the same unless you delete them.

    python3 tools/skate-places/build_central_park.py
"""
import base64
import json
import math
import os
import random
import re
import subprocess
import sys
import urllib.request

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
CACHE = os.path.join(HERE, "cache")
OUT = os.path.join(ROOT, "StudioKit", "Sources", "StudioKit", "Resources", "SkatePlaces", "central-park.json")
KITH = os.path.expanduser(os.environ.get("KITH", "~/dev/kith"))

WEST, SOUTH, EAST, NORTH = -73.9745, 40.7720, -73.9655, 40.7815
# SQUARE IN DEGREES, NOT METRES. The ImageServer widens the box until its pixels
# are square in degrees and says so only in the JSON reply: asked for 380x528
# over this box, it returned 40.7705 to 40.7830 instead of 40.7720 to 40.7815,
# and every height landed 30 m off its place (Bethesda's plaza read 23 m, not 17).
# 500x528 keeps the box as asked: about 1.5 m a cell east-west, 2.0 m north-south.
COLS, ROWS = 500, 528
LAT0, LON0 = 40.7743616, -73.9705919      # Bethesda Fountain
M_LAT = 111132.954 - 559.822 * math.cos(2 * math.radians(LAT0))
M_LON = 111412.84 * math.cos(math.radians(LAT0))
UA = {"User-Agent": "duck-studio-skate-places/1"}

# Cover classes. The order is the drawing order: later wins.
LAWN, GARDEN, WOOD, PITCH, SAND, ROCK, WATER, DIRT, PAVED, BUILDING = range(10)
NAMES = ["lawn", "garden", "wood", "pitch", "sand", "rock", "water", "dirt", "paved", "building"]


def local(lat, lon):
    return ((lon - LON0) * M_LON, (lat - LAT0) * M_LAT)


def fetch(name, url):
    path = os.path.join(CACHE, name)
    if not os.path.exists(path):
        os.makedirs(CACHE, exist_ok=True)
        with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
            open(path, "wb").write(r.read())
    return path


def ground():
    url = ("https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage"
           f"?bbox={WEST},{SOUTH},{EAST},{NORTH}&bboxSR=4326&imageSR=4326&size={COLS},{ROWS}"
           "&format=tiff&pixelType=F32&noDataInterpretation=esriNoDataMatchAny"
           "&interpolation=RSP_BilinearInterpolation&compression=None&f=image")
    meta = json.load(urllib.request.urlopen(urllib.request.Request(url.replace("f=image", "f=json"), headers=UA), timeout=60))
    ext = meta["extent"]
    assert abs(ext["ymin"] - SOUTH) < 1e-5 and abs(ext["ymax"] - NORTH) < 1e-5 and abs(ext["xmin"] - WEST) < 1e-5, ext
    z = np.array(Image.open(fetch("dem.tif", url)), dtype=np.float32)
    assert z.shape == (ROWS, COLS), z.shape
    assert 0 < z.min() and z.max() < 80, (z.min(), z.max())
    return z


def osm():
    path = fetch("park.osm", f"https://api.openstreetmap.org/api/0.6/map?bbox={WEST},{SOUTH},{EAST},{NORTH}")
    xml = open(path, encoding="utf-8").read()

    def tags(body):
        return {m[0]: m[1].replace("&amp;", "&").replace("&#39;", "'").replace("&quot;", '"')
                for m in re.findall(r'<tag k="([^"]+)" v="([^"]*)"/>', body or "")}
    nodes = {}
    for m in re.finditer(r'<node id="(\d+)"[^>]*?lat="([-\d.]+)" lon="([-\d.]+)"[^>]*?(/>|>([\s\S]*?)</node>)', xml):
        nodes[m[1]] = (float(m[2]), float(m[3]), tags(m[5]))
    ways = {}
    for m in re.finditer(r'<way id="(\d+)"[^>]*>([\s\S]*?)</way>', xml):
        ways[m[1]] = (re.findall(r'<nd ref="(\d+)"/>', m[2]), tags(m[2]))
    rels = []
    for m in re.finditer(r'<relation id="(\d+)"[^>]*>([\s\S]*?)</relation>', xml):
        rels.append((re.findall(r'<member type="(\w+)" ref="(\d+)" role="([^"]*)"/>', m[2]), tags(m[2])))
    return nodes, ways, rels


def cover_of(t):
    if "building" in t or t.get("building:part"):
        return BUILDING
    n, l, le = t.get("natural"), t.get("landuse"), t.get("leisure")
    if n == "water" or t.get("water") or l == "basin" or n == "bay":
        return WATER
    if n in ("wood", "scrub") or l == "forest":
        return WOOD
    if n in ("bare_rock", "rock", "scree"):
        return ROCK
    if n == "sand" or le == "playground" and t.get("surface") == "sand":
        return SAND
    if le == "pitch":
        return PITCH
    if le == "garden" or l in ("flowerbed",):
        return GARDEN
    if l in ("grass", "meadow") or le == "park":
        return LAWN
    if t.get("area:highway") or (t.get("highway") == "pedestrian" and t.get("area") == "yes") or t.get("amenity") == "parking":
        return PAVED
    return None


def pixel(lat, lon):
    return ((lon - WEST) / (EAST - WEST) * COLS, (NORTH - lat) / (NORTH - SOUTH) * ROWS)


def rings(member_ways, ways, nodes):
    """Join a relation's member ways into closed rings of node ids."""
    segs = [list(ways[w][0]) for w in member_ways if w in ways and len(ways[w][0]) > 1]
    out = []
    while segs:
        ring = segs.pop(0)
        grown = True
        while ring[0] != ring[-1] and grown:
            grown = False
            for i, s in enumerate(segs):
                if s[0] == ring[-1]:
                    ring += s[1:]
                elif s[-1] == ring[-1]:
                    ring += s[::-1][1:]
                elif s[-1] == ring[0]:
                    ring = s[:-1] + ring
                elif s[0] == ring[0]:
                    ring = s[::-1][:-1] + ring
                else:
                    continue
                segs.pop(i)
                grown = True
                break
        out.append(ring)
    return out


def height_of(t):
    for key in ("height", "building:height"):
        v = re.match(r"[\d.]+", t.get(key, ""))
        if v:
            return float(v[0])
    lv = re.match(r"\d+", t.get("building:levels", ""))
    if lv:
        return int(lv[0]) * 3.3 + 1.5
    return 8.0


def main():
    z = ground()
    nodes, ways, rels = osm()
    img = Image.new("L", (COLS, ROWS), LAWN)
    draw = ImageDraw.Draw(img)
    areas = []                         # (cover, [pixel points]) to draw in cover order
    for ids, t in ways.values():
        c = cover_of(t)
        if c is None or len(ids) < 4 or ids[0] != ids[-1]:
            continue
        pts = [pixel(*nodes[i][:2]) for i in ids if i in nodes]
        if len(pts) >= 3:
            areas.append((c, pts, False))
    for members, t in rels:
        c = cover_of(t)
        if c is None or t.get("type") != "multipolygon":
            continue
        for role in ("outer", "inner"):
            for ring in rings([r for (ty, r, ro) in members if ty == "way" and ro == role], ways, nodes):
                pts = [pixel(*nodes[i][:2]) for i in ring if i in nodes]
                if len(pts) >= 3:
                    areas.append((c, pts, role == "inner"))
    for c, pts, inner in sorted(areas, key=lambda a: (a[0], a[2])):
        draw.polygon(pts, fill=LAWN if inner else c)

    # Paths, by how wide they are on the ground, and bridges lifted to their banks.
    widths = {"footway": 3.0, "path": 2.2, "pedestrian": 4.0, "steps": 3.0, "track": 3.0, "cycleway": 3.5,
              "service": 4.5, "living_street": 5, "unclassified": 7, "tertiary": 9, "secondary": 10,
              "residential": 9, "primary": 12}
    bridge_mask = Image.new("L", (COLS, ROWS), 0)
    bdraw = ImageDraw.Draw(bridge_mask)
    bridges = []
    for ids, t in ways.values():
        h = t.get("highway")
        if h not in widths:
            continue
        pts = [pixel(*nodes[i][:2]) for i in ids if i in nodes]
        if len(pts) < 2:
            continue
        surface = t.get("surface", "")
        c = DIRT if surface in ("dirt", "ground", "compacted", "unpaved", "fine_gravel", "gravel", "earth") else PAVED
        w = max(1, round(widths[h] / 2.0))
        draw.line(pts, fill=c, width=w)
        if t.get("bridge") in ("yes", "viaduct"):
            bdraw.line(pts, fill=len(bridges) + 1, width=w + 1)
            ends = [nodes[ids[0]], nodes[ids[-1]]]
            bridges.append([float(z[int(min(max(py, 0), ROWS - 1)), int(min(max(px, 0), COLS - 1))])
                            for px, py in (pixel(*e[:2]) for e in ends)])
    cover = np.array(img, dtype=np.uint8)
    bm = np.array(bridge_mask)
    for k, ends in enumerate(bridges):
        # The survey sees the water under a bridge; the deck is level with its higher bank.
        z[bm == k + 1] = np.maximum(z[bm == k + 1], max(ends))

    # Trees: OSM's own, then the woods filled in.
    rng = random.Random(1857)          # the year the park was planned
    trees = []
    for lat, lon, t in nodes.values():
        if t.get("natural") == "tree":
            e, n = local(lat, lon)
            h = height_of(t) if "height" in t else rng.uniform(10, 20)
            trees.append([round(e, 1), round(n, 1), round(h, 1), 1])
    step = 3                           # one try every 6 m
    for r in range(0, ROWS, step):
        for c in range(0, COLS, step):
            if cover[r, c] != WOOD or rng.random() > 0.62:
                continue
            lon = WEST + (c + rng.random() * step) / COLS * (EAST - WEST)
            lat = NORTH - (r + rng.random() * step) / ROWS * (NORTH - SOUTH)
            e, n = local(lat, lon)
            trees.append([round(e, 1), round(n, 1), round(rng.uniform(9, 22), 1), 0])
    # Lawns have the odd tree too, as the real ones do.
    for r in range(0, ROWS, 9):
        for c in range(0, COLS, 9):
            if cover[r, c] == LAWN and rng.random() < 0.18:
                lon = WEST + (c + rng.random() * 9) / COLS * (EAST - WEST)
                lat = NORTH - (r + rng.random() * 9) / ROWS * (NORTH - SOUTH)
                e, n = local(lat, lon)
                trees.append([round(e, 1), round(n, 1), round(rng.uniform(8, 18), 1), 0])

    # Buildings inside the box, with heights.
    blocks = []
    for ids, t in ways.values():
        if "building" not in t or len(ids) < 4:
            continue
        pts = [local(*nodes[i][:2]) for i in ids[:-1] if i in nodes]
        if len(pts) < 3:
            continue
        px = [pixel(*nodes[i][:2]) for i in ids if i in nodes]
        cx = min(max(int(sum(p[0] for p in px) / len(px)), 0), COLS - 1)
        cy = min(max(int(sum(p[1] for p in px) / len(px)), 0), ROWS - 1)
        blocks.append({"name": t.get("name", ""), "base": round(float(z[cy, cx]), 1),
                       "h": round(height_of(t), 1), "c": [[round(e, 1), round(n, 1)] for e, n in pts]})

    # Kith's route and skyline, from the generated files in the Kith repo.
    route = json.loads(subprocess.check_output(
        ["node", "-e", "import('%s/worker/park_route.js').then(m=>process.stdout.write(JSON.stringify(m.PARK_ROUTE)))" % KITH]))
    src = open(os.path.join(KITH, "src", "05i_park_scene.js"), encoding="utf-8").read()
    scene = json.loads(src[src.index("{"):src.rindex("}") + 1])
    # [east, north, height, width, base] for the far buildings (Kith keeps a sixth, twin towers; not drawn here).
    skyline = [s[:5] for s in scene["skyline"]]
    landmarks = []
    for p in route["places"]:
        s = p["s"]
        line = route["line"]
        seg = min(line, key=lambda v: abs(v[0] - s))
        landmarks.append({"name": p["name"], "kind": p["kind"], "e": seg[1], "n": seg[2]})

    sw = local(SOUTH, WEST)
    ne = local(NORTH, EAST)
    heights = np.round(z[::-1] * 10).astype("<i2")      # rows south to north
    out = {
        "credit": "Ground: USGS 3DEP 1 m elevation (lidar, public domain). Map, trees and buildings: "
                  "OpenStreetMap contributors (ODbL). Route and skyline: Kith (kithgame.com).",
        "origin": {"lat": LAT0, "lon": LON0, "name": "Bethesda Fountain"},
        "grid": {"east": round(sw[0], 2), "north": round(sw[1], 2), "cols": COLS, "rows": ROWS,
                 "de": round((ne[0] - sw[0]) / COLS, 4), "dn": round((ne[1] - sw[1]) / ROWS, 4)},
        "classes": NAMES,
        "heights_dm": base64.b64encode(heights.tobytes()).decode(),
        "cover": base64.b64encode(cover[::-1].astype(np.uint8).tobytes()).decode(),
        "route": [[p[0], p[1], p[2]] for p in route["line"]],
        "landmarks": landmarks,
        "trees": trees,
        "blocks": blocks,
        "skyline": skyline,
    }
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    json.dump(out, open(OUT, "w"), separators=(",", ":"))
    counts = {NAMES[k]: int((cover == k).sum()) for k in range(len(NAMES))}
    print(f"wrote {OUT}: {os.path.getsize(OUT) // 1024} KB; ground {z.min():.1f} to {z.max():.1f} m; "
          f"{len(trees)} trees ({sum(t[3] for t in trees)} mapped); {len(blocks)} buildings; "
          f"{len(skyline)} on the skyline; {len(bridges)} bridges; cover {counts}")
    # A picture to eyeball the raster against a map.
    pal = [(120, 190, 90), (150, 200, 110), (40, 110, 50), (170, 210, 120), (230, 210, 150), (150, 150, 140),
           (60, 120, 200), (170, 140, 100), (210, 210, 200), (90, 80, 80)]
    rgb = np.array(pal, dtype=np.uint8)[cover]
    Image.fromarray(rgb).save(os.path.join(CACHE, "cover.png"))


if __name__ == "__main__":
    sys.exit(main())
