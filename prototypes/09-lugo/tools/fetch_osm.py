"""Download the centre of Lugo from OpenStreetMap into data/lugo.osm.json.

Run from the prototype folder:  python3 tools/fetch_osm.py
Data (c) OpenStreetMap contributors, ODbL. Stdlib only.
"""

import json
import pathlib
import urllib.parse
import urllib.request

# south, west, north, east: the historic centre plus a ring of streets around it.
BBOX = (44.4150, 11.9000, 44.4265, 11.9190)
ENDPOINT = "https://overpass-api.de/api/interpreter"

QUERY = f"""
[out:json][timeout:60];
(
  way["building"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  relation["building"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["highway"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["waterway"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["natural"="water"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["leisure"~"park|garden|pitch"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["landuse"~"grass|meadow|farmland|recreation_ground"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  nwr["amenity"~"^(bar|pub|cafe|nightclub|restaurant|fast_food|ice_cream)$"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
  way["man_made"="bridge"]({BBOX[0]},{BBOX[1]},{BBOX[2]},{BBOX[3]});
);
out body geom;
"""


def main() -> None:
    out = pathlib.Path(__file__).resolve().parent.parent / "data" / "lugo.osm.json"
    body = urllib.parse.urlencode({"data": QUERY}).encode()
    req = urllib.request.Request(ENDPOINT, data=body, headers={"User-Agent": "godot-prototype/0.1"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        data = json.load(resp)
    data["bbox"] = BBOX
    out.write_text(json.dumps(data, separators=(",", ":")))
    print(f"{len(data['elements'])} elements -> {out} ({out.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
