# 09 — Lugo

**Question:** walking the real centre of Lugo, rebuilt from map data — do you recognise it, and do you want to turn the corner?

First step towards an exploration game driven by curiosity, set in a real town.
No mystery yet, no goal, no loop: just the centre of Lugo di Romagna in grey
boxes, walkable in first person. The buildings are extruded from their
OpenStreetMap footprints, the streets are flat ribbons, the Canale dei Mulini is
a blue strip.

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

- **Do you know where you are** without the names? Turn `L` on only to check.
- Is there a moment where you want to see what is round the corner, or behind a wall?
- What is missing that would make it *Lugo* and not a generic grid: porticoes,
  the Pavaglione's arcade, the height of a specific building, a sound?

## Data

`data/lugo.osm.json` is a snapshot of the centre from OpenStreetMap, taken with
`python3 tools/fetch_osm.py`. Re-running it refreshes the town.

Map data © OpenStreetMap contributors, available under the
[Open Database License](https://www.openstreetmap.org/copyright).
