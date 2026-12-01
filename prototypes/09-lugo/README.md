# 09 — Lugo

**Question:** walking the real centre of Lugo, rebuilt from map data — do you recognise it, and do you want to turn the corner?

The centre of Lugo di Romagna **at night**, walkable in first person. The
buildings are extruded from their OpenStreetMap footprints, with windows drawn
on the façades and some of them lit; street lamps line every street; the bars,
pubs and cafés mapped in OSM have a neon sign and a lit shop window.

Where it is heading: a night out in Lugo, going from one place to the next. No
goal yet — this is the town that night would happen in.

## Playing it

Open **this folder** as a Godot 4 project, then F5. Or `make run P=09` from the
repo root.

| | |
| --- | --- |
| walk / run | `W` `A` `S` `D` (or arrows), hold `Shift` |
| jump | `Space` |
| fly (no collisions; `Space` goes up) | `F` |
| landmark names | `L` |
| debug line | `Tab` |
| free the mouse / take it back | `Esc` / click |

You start in the street next to the Rocca, facing it.

## What to watch

- Does the town at night feel like somewhere you could spend an evening?
- Can you find your way to a sign you spot down the street?
- Are the venues the right ones? OSM has about twenty; the list is printed by
  `godot --path . -- --shot=/tmp/x.png`.

## Data

`data/lugo.osm.json` is a snapshot of the centre from OpenStreetMap, taken with
`python3 tools/fetch_osm.py`. Re-running it refreshes the town.

Map data © OpenStreetMap contributors, available under the
[Open Database License](https://www.openstreetmap.org/copyright).
