"""Cut the centre of Lugo out of a DBTR extraction (Regione Emilia-Romagna
topographic database) and write it as the diorama's building data.

    python3 tools/convert_dbtr.py path/to/estraz_procons.json

The extraction is booked per comune on the regional Geoportale and arrives as
one GeoJSON with a FeatureCollection per layer, already in WGS84. It is not
committed; the cut-out it produces (data/dbtr_centre.json) is.

Besides cropping, it marks every wall shared with a neighbour at least as tall
("party" walls): those get no eave and no windows in the diorama, which is what
turns a row of houses into one roof line instead of a row of pyramids.
"""

import json
import math
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
OSM = HERE / "data" / "lugo.osm.json"
OUT = HERE / "data" / "dbtr_centre.json"

CENTRE = (170.0, 40.0)   # metres, same frame as the game (origin: OSM bbox centre)
RADIUS = 260.0           # a margin beyond the diorama's 230 m cut
PARTY_TOL = 0.35         # metres between two walls that count as one
CELL = 6.0


def main(src: str) -> None:
    bbox = json.loads(OSM.read_text())["bbox"]
    lon0 = (bbox[1] + bbox[3]) / 2
    lat0 = (bbox[0] + bbox[2]) / 2
    k = math.cos(math.radians(lat0))

    def xz(c):
        return ((c[0] - lon0) * 111320 * k, -(c[1] - lat0) * 110540)

    def near(geom_coords) -> bool:
        return any(math.dist(xz(c), CENTRE) < RADIUS for c in geom_coords)

    def rnd(ring):
        return [[round(c[0], 7), round(c[1], 7)] for c in ring]

    data = json.loads(Path(src).read_text())

    # Buildings: one volume per height step.
    churches = {
        f["properties"]["ID_E"]
        for f in data["V_EDI_GPG"]["features"]
        if f["properties"].get("D_TY_EDI") == "chiesa/basilica"
    }
    volumes = []
    for f in data["V_UVL_GPG"]["features"]:
        g = f["geometry"]
        if not g or g["type"] != "Polygon" or not near(g["coordinates"][0]):
            continue
        h = f["properties"].get("H_UVL") or 0
        if h <= 0:
            continue
        rings = [r[:-1] if r[0] == r[-1] else r for r in g["coordinates"]]
        volumes.append({
            "outer": rnd(rings[0]),
            "holes": [rnd(r) for r in rings[1:]],
            "h": float(h),
            "church": f["properties"].get("EDI_ID_E") in churches,
        })

    _mark_party_walls(volumes, xz)

    def polys(layer, field, kinds):
        out = []
        for f in data[layer]["features"]:
            g = f["geometry"]
            if g and g["type"] == "Polygon" and f["properties"].get(field) in kinds and near(g["coordinates"][0]):
                out.append({"kind": f["properties"][field], "ring": rnd(g["coordinates"][0][:-1])})
        return out

    result = {
        "source": "Regione Emilia-Romagna, Database Topografico Regionale (DBTR), CC BY 4.0",
        "volumes": volumes,
        "green": polys("V_PSR_GPG", "D_TY_PSR", {"alberi", "aiuola", "giardino"}),
        "monuments": polys("V_MED_GPG", "D_TY_MED", {"monumento", "fontana"}),
    }
    OUT.write_text(json.dumps(result, separators=(",", ":")))
    party = sum(sum(v["party"]) for v in volumes)
    edges = sum(len(v["party"]) for v in volumes)
    print(f"{len(volumes)} volumes, {party}/{edges} outer walls shared, "
          f"{len(result['green'])} green areas, {len(result['monuments'])} monuments -> {OUT}")


def _mark_party_walls(volumes, xz) -> None:
    """`party[i]` is true when outer edge i lies on a wall of another volume at
    least as tall (within half a metre)."""
    grid = defaultdict(list)
    segs = []
    for vi, v in enumerate(volumes):
        pts = [xz(c) for c in v["outer"]]
        v["_pts"] = pts
        for ring in [v["outer"]] + v["holes"]:
            p = [xz(c) for c in ring]
            for i in range(len(p)):
                a, b = p[i], p[(i + 1) % len(p)]
                si = len(segs)
                segs.append((vi, a, b))
                for cell in _cells(a, b):
                    grid[cell].append(si)

    for vi, v in enumerate(volumes):
        pts = v.pop("_pts")
        flags = []
        for i in range(len(pts)):
            a, b = pts[i], pts[(i + 1) % len(pts)]
            m = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
            shared = False
            for si in grid[(int(m[0] // CELL), int(m[1] // CELL))]:
                vj, c, d = segs[si]
                if vj == vi or volumes[vj]["h"] < v["h"] - 0.5:
                    continue
                if _dist_to_seg(m, c, d) < PARTY_TOL:
                    shared = True
                    break
            flags.append(shared)
        v["party"] = flags


def _cells(a, b):
    n = max(1, int(math.dist(a, b) / (CELL / 2)))
    seen = set()
    for t in range(n + 1):
        x = a[0] + (b[0] - a[0]) * t / n
        y = a[1] + (b[1] - a[1]) * t / n
        seen.add((int(x // CELL), int(y // CELL)))
    return seen


def _dist_to_seg(p, a, b) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    l2 = dx * dx + dy * dy
    if l2 == 0:
        return math.dist(p, a)
    t = max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l2))
    return math.dist(p, (a[0] + t * dx, a[1] + t * dy))


if __name__ == "__main__":
    main(sys.argv[1])
