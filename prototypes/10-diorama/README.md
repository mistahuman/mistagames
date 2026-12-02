# 10 — Diorama

**Question:** the centre of Lugo as a miniature you turn in your hands — do you recognise it, and do you want to look closer?

The square between the Rocca, the Pavaglione and the Baracca monument, cut out
as a round model on a wooden base, in a warm afternoon light. Hip roofs,
small windows with shutters, the Rocca with its battlements, the monument with
its wing. Close up, the depth of field narrows like a photo of a real model.

Where it is heading: a knob that turns the model through the town's eras
(direction A of the 2026-12-01 brainstorm). Not built yet: first the model has
to be right.

## Playing it

Open **this folder** as a Godot 4 project, then F5. Or `make run P=10` from the
repo root.

| | |
| --- | --- |
| turn | left drag, or `Q` `E` |
| pan | right drag, or `W` `A` `S` `D` / arrows |
| zoom | wheel, or `Z` `X` |
| tilt | `R` `F` |
| landmark names | `L` |
| back to the start view | `Home` |
| hide the help line | `Tab` |

## What to watch

- Do you recognise the square at a glance? Which building gives it away, and
  which one looks wrong?
- Does the miniature look make you want to zoom in, or is it a map?

Buildings are the regional topographic database's volumes: one per height
step, with their real eave height. Colours, windows and roof shapes are
generated, not surveyed.

## Data

`data/dbtr_centre.json` holds the buildings, trees, flower beds and the
monument around the square, cut from a DBTR extraction for the comune of Lugo
(booked on the regional Geoportale, not committed) with
`python3 tools/convert_dbtr.py path/to/estraz_procons.json`. Without it the
diorama falls back to OSM blocks.
Building data: Regione Emilia-Romagna, Database Topografico Regionale,
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

`data/lugo.osm.json` is the same OpenStreetMap snapshot as prototype 09, used
for streets, squares, parks and names.
Map data © OpenStreetMap contributors, available under the
[Open Database License](https://www.openstreetmap.org/copyright).

`godot --path . -- --shot=out.png [--yaw=d] [--pitch=d] [--dist=m] [--focus=x,z] [--labels] [--nohud]`
renders one frame and quits.
