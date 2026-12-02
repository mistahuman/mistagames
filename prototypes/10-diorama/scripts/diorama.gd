extends Node3D

## The centre of Lugo cut out as a round miniature on a wooden base. Built at
## runtime from a list of volumes (footprint + height). Buildings come from the
## regional topographic database (DBTR: one volume per height step, real
## heights) when `data/dbtr_centre.json` is there, otherwise from OpenStreetMap,
## which in Lugo maps whole blocks as one building with no height. Streets,
## squares and names always come from OSM.

const DATA := "res://data/lugo.osm.json"
const DBTR := "res://data/dbtr_centre.json"
const WALLS_SHADER := preload("res://scripts/walls.gdshader")
const M_PER_DEG_LAT := 110_540.0
const M_PER_DEG_LON := 111_320.0

## Centre of the cut-out, in the same metres as prototype 09: between the
## Rocca, the Pavaglione and the Baracca monument.
@export var centre := Vector2(170.0, 40.0)
@export var radius := 230.0
@export var base_depth := 7.0
@export var level_height := 3.2
## Placeholder height for volumes without one. OSM here has none; DBTR will.
@export var default_levels := 3
@export var church_height := 16.0
@export var bay_width := 3.2
## Hip roofs: the slope, and the widest band tried before falling back to narrower ones.
@export var roof_slope := 0.42
@export var roof_bands: PackedFloat32Array = [7.0, 5.0, 3.5, 2.4, 1.5]

const ROAD_WIDTH := {
	"primary": 10.0, "secondary": 9.0, "tertiary": 8.0, "unclassified": 6.5,
	"residential": 6.0, "living_street": 5.0, "service": 4.0, "pedestrian": 6.0,
	"footway": 2.5, "cycleway": 2.5, "path": 2.0, "steps": 2.5,
}
const PAVED := ["pedestrian", "footway", "cycleway", "path", "steps", "living_street"]

# A miniature palette: the plaster tones of the centre, a touch cleaner than life.
const PLASTER := [
	Color("#e3b77a"), Color("#d98f6c"), Color("#efd9a0"), Color("#f1e6cf"),
	Color("#e5a99a"), Color("#d8c3a0"), Color("#e9c98f"), Color("#c9876a"),
]
const ROOFS := [Color("#b4583a"), Color("#a84e35"), Color("#bf6a45"), Color("#9c4a33")]
const BRICK := Color("#a5533a")
const GROUND := Color("#d9d2c1")
const ASPHALT := Color("#8d8b88")
const STONE := Color("#c8bfae")
const GRASS := Color("#8fa865")
const WATER := Color("#5d8f9c")
const WOOD := Color("#6b4a32")

var origin := Vector2.ZERO
var lon_scale := 1.0
var landmarks := {}                 # name -> Vector3 above the building
var labels := Node3D.new()
var volume_count := 0
var roofs_hipped := 0

var _circle := PackedVector2Array()
var _walls := SurfaceTool.new()
var _solid := SurfaceTool.new()     # roofs, monument, merlons: vertex colour only
var _ground := SurfaceTool.new()
var _named: Array = []              # [footprint, name, kind] of OSM buildings with a name
var _trees: Array[Vector3] = []
var _monument := Vector2(211.2, 81.4)
var source := "OSM"


func _ready() -> void:
	for i in 96:
		var a := TAU * i / 96.0
		_circle.append(centre + Vector2(cos(a), sin(a)) * radius)
	for st in [_walls, _solid, _ground]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var vols := _load_osm()
	if FileAccess.file_exists(DBTR):
		vols = _load_dbtr()
		source = "DBTR"
	for v: Dictionary in vols:
		_volume(v)
		volume_count += 1
	_baracca(_monument, Vector2(236.0, 60.0))
	_base()
	_plant_trees()

	var wm := ShaderMaterial.new()
	wm.shader = WALLS_SHADER
	_commit(_walls, wm, true)
	_commit(_solid, _vertex_material(), true)
	_commit(_ground, _vertex_material(), false)
	_make_labels()


# --- source: OpenStreetMap ---------------------------------------------------

## Every building, ground area and street inside the cut-out. Ground features
## are drawn here directly; buildings come back as volumes:
## {outer: PackedVector2Array, holes: Array, height: float, kind: String, name: String}
func _load_osm() -> Array:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var bbox: Array = data["bbox"]
	origin = Vector2((bbox[1] + bbox[3]) / 2.0, (bbox[0] + bbox[2]) / 2.0)
	lon_scale = cos(deg_to_rad(origin.y))
	var out := []
	for e: Dictionary in data["elements"]:
		var tags: Dictionary = e.get("tags", {})
		if tags.has("building"):
			var rings := _rings(e)
			if tags.has("name") and not rings[0].is_empty():
				_named.append([rings[0][0], tags["name"], tags["building"]])
			for outer: PackedVector2Array in rings[0]:
				for v in _clip_volume(outer, rings[1]):
					v["height"] = _osm_height(tags)
					v["kind"] = tags["building"]
					v["name"] = tags.get("name", "")
					out.append(v)
		elif tags.has("highway"):
			var kind: String = tags["highway"]
			if not ROAD_WIDTH.has(kind) or tags.get("tunnel", "no") != "no":
				continue
			var line := _project(e["geometry"])
			var colour := STONE if kind in PAVED else ASPHALT
			var y := 0.12 if kind in PAVED else 0.1
			if tags.get("area", "") == "yes":
				_flat_clipped(_open(line), y, colour)
			else:
				for part in Geometry2D.intersect_polyline_with_polygon(line, _circle):
					_ribbon(part, ROAD_WIDTH[kind], y, colour)
		elif tags.has("waterway") and tags.get("tunnel", "") != "culvert":
			for part in Geometry2D.intersect_polyline_with_polygon(_project(e["geometry"]), _circle):
				_ribbon(part, 5.0, 0.08, WATER)
		elif tags.get("natural", "") == "water":
			_flat_clipped(_project(e["geometry"]), 0.08, WATER)
		elif tags.has("leisure") or tags.get("landuse", "") in ["grass", "park", "village_green"]:
			_flat_clipped(_project(e["geometry"]), 0.05, GRASS)
	return out


# --- source: regional topographic database -----------------------------------

## Volumes from the DBTR cut-out (see tools/convert_dbtr.py). A volume takes the
## name of the named OSM building its centre falls in, so the Rocca still gets
## its battlements and the labels still work.
func _load_dbtr() -> Array:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DBTR))
	var out := []
	for v: Dictionary in data["volumes"]:
		var outer := _lonlat(v["outer"])
		var holes: Array[PackedVector2Array] = []
		for h: Array in v["holes"]:
			holes.append(_lonlat(h))
		var name := ""
		var kind := "church" if v["church"] else "yes"
		var c := _mean(outer)
		for n: Array in _named:
			if Geometry2D.is_point_in_polygon(c, n[0]):
				name = n[1]
				break
		var party: Array = v["party"]
		for part: Dictionary in _clip_volume(outer, holes):
			part["height"] = float(v["h"])
			part["kind"] = kind
			part["name"] = name
			# A cut volume has new edges: its shared-wall flags no longer line up.
			part["party"] = party if part["outer"] == outer else []
			out.append(part)
	for g: Dictionary in data["green"]:
		var ring := _lonlat(g["ring"])
		if g["kind"] == "alberi":
			_scatter_trees(ring)
		else:
			_flat_clipped(ring, 0.06, GRASS)
	for m: Dictionary in data["monuments"]:
		if m["kind"] == "monumento":
			var ring := _lonlat(m["ring"])
			if _mean(ring).distance_to(_monument) < 15.0:
				_monument = _mean(ring)
	return out


func _lonlat(pts: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in pts:
		out.append(to_xz(p[0], p[1]))
	return out


func _mean(ring: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in ring:
		c += p
	return c / maxf(1.0, ring.size())


func _osm_height(tags: Dictionary) -> float:
	if tags.has("height"):
		return float(tags["height"])
	if tags.has("building:levels"):
		return float(tags["building:levels"]) * level_height + 1.0
	match tags["building"]:
		"church", "cathedral", "chapel":
			return church_height
		"garage", "garages", "shed", "roof", "kiosk":
			return 3.0
	return default_levels * level_height + 1.0


func to_xz(lon: float, lat: float) -> Vector2:
	return Vector2((lon - origin.x) * M_PER_DEG_LON * lon_scale, -(lat - origin.y) * M_PER_DEG_LAT)


func _project(geometry: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Dictionary in geometry:
		out.append(to_xz(p["lon"], p["lat"]))
	return out


## [outer rings, inner rings], each ring open (no repeated last point).
func _rings(e: Dictionary) -> Array:
	var outer: Array[PackedVector2Array] = []
	var inner: Array[PackedVector2Array] = []
	if e["type"] == "way":
		outer.append(_open(_project(e["geometry"])))
		return [outer, inner]
	for role in ["outer", "inner"]:
		var parts: Array[PackedVector2Array] = []
		for m: Dictionary in e["members"]:
			if m.get("role") == role and m.has("geometry"):
				parts.append(_project(m["geometry"]))
		for ring in _stitch(parts):
			if role == "outer":
				outer.append(_open(ring))
			else:
				inner.append(_open(ring))
	return [outer, inner]


func _stitch(parts: Array[PackedVector2Array]) -> Array[PackedVector2Array]:
	var rings: Array[PackedVector2Array] = []
	while not parts.is_empty():
		var ring: PackedVector2Array = parts.pop_back()
		var grew := true
		while ring[0].distance_to(ring[ring.size() - 1]) > 0.01 and grew:
			grew = false
			for i in parts.size():
				var p := parts[i]
				if p[0].distance_to(ring[ring.size() - 1]) < 0.01:
					ring.append_array(p.slice(1))
				elif p[p.size() - 1].distance_to(ring[ring.size() - 1]) < 0.01:
					var r := p.duplicate()
					r.reverse()
					ring.append_array(r.slice(1))
				else:
					continue
				parts.remove_at(i)
				grew = true
				break
		if ring[0].distance_to(ring[ring.size() - 1]) <= 0.01:
			rings.append(ring)
	return rings


func _open(ring: PackedVector2Array) -> PackedVector2Array:
	if ring.size() > 1 and ring[0].distance_to(ring[ring.size() - 1]) < 0.01:
		return ring.slice(0, ring.size() - 1)
	return ring


# --- cutting to the circle ---------------------------------------------------

## The parts of a footprint inside the circle. Holes survive only where the
## outline was not cut, which is every courtyard in practice.
func _clip_volume(outer: PackedVector2Array, holes: Array) -> Array:
	if outer.size() < 3:
		return []
	var inside := true
	var any := false
	for p in outer:
		var d := p.distance_to(centre) <= radius
		inside = inside and d
		any = any or d
	if inside:
		var hs: Array[PackedVector2Array] = []
		for h: PackedVector2Array in holes:
			if Geometry2D.is_point_in_polygon(h[0], outer):
				hs.append(h)
		return [{"outer": outer, "holes": hs}]
	if not any and not Geometry2D.is_point_in_polygon(centre, outer):
		return []
	var out := []
	for part in Geometry2D.intersect_polygons(outer, _circle):
		var none: Array[PackedVector2Array] = []
		out.append({"outer": part, "holes": none})
	return out


func _flat_clipped(ring: PackedVector2Array, y: float, colour: Color) -> void:
	ring = _open(ring)
	if ring.size() < 3:
		return
	for part in Geometry2D.intersect_polygons(ring, _circle):
		_flat(_ground, part, y, colour, Vector3.UP)


# --- buildings ---------------------------------------------------------------

func _volume(v: Dictionary) -> void:
	var outer: PackedVector2Array = v["outer"]
	var holes: Array = v["holes"]
	var h: float = v["height"]
	var seed := absi(hash(outer[0])) % 9973
	var kind: String = v["kind"]
	var name: String = v["name"]
	var plaster: Color = PLASTER[seed % PLASTER.size()]
	var roof: Color = ROOFS[seed % ROOFS.size()]
	var rocca := name == "Rocca di Lugo"
	if rocca:
		plaster = BRICK

	# Orient every ring so the building is on its left: outer anticlockwise,
	# courtyards clockwise. Walls then face right, roof bands slope left.
	# Party flags follow the outer ring's edges; flip them with it.
	var party: Array = v.get("party", [])
	if party.size() != outer.size():
		party = []
		party.resize(outer.size())
		party.fill(false)
	if _area(outer) < 0.0:
		outer = outer.duplicate()
		outer.reverse()
		var p2 := []
		for i in party.size():
			p2.append(party[(party.size() - 2 - i + party.size()) % party.size()])
		party = p2
	var hs: Array[PackedVector2Array] = []
	for hole: PackedVector2Array in holes:
		hs.append(_oriented(hole, false))
	_wall_ring(outer, h, plaster, seed, not rocca, party)
	for ring in hs:
		_wall_ring(ring, h, plaster, seed, not rocca)
	if rocca:
		for ring in [outer] + hs:
			_merlons(ring, h)

	if rocca or kind in ["roof", "kiosk"] or not party.has(false):
		_roof_flat(outer, hs, h, roof.darkened(0.1) if not rocca else BRICK.darkened(0.15))
	else:
		_roof_hip(outer, hs, h, roof, party)
	if name != "":
		var c := Vector2.ZERO
		for p in outer:
			c += p
		landmarks[name] = Vector3(c.x / outer.size(), h + 6.0, c.y / outer.size())


func _oriented(ring: PackedVector2Array, anticlockwise: bool) -> PackedVector2Array:
	if (_area(ring) > 0.0) != anticlockwise:
		ring = ring.duplicate()
		ring.reverse()
	return ring


func _wall_ring(ring: PackedVector2Array, h: float, plaster: Color, seed: int, windows := true, party: Array = []) -> void:
	_walls.set_color(plaster.srgb_to_linear())
	_walls.set_uv2(Vector2(seed, h))
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var d := b - a
		if d.length() < 0.05:
			continue
		var n := Vector3(d.y, 0.0, -d.x).normalized()
		var blank: bool = not windows or (i < party.size() and party[i])
		var bays := 0.0 if blank else roundf(d.length() / bay_width)
		var u1 := bays if bays >= 1.0 else -1.0
		var u0 := 0.0 if bays >= 1.0 else -1.0
		var A := Vector3(a.x, 0.0, a.y)
		var B := Vector3(b.x, 0.0, b.y)
		var up := Vector3.UP * h
		_tri_uv(A, B, B + up, Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, h), n)
		_tri_uv(A, B + up, A + up, Vector2(u0, 0.0), Vector2(u1, h), Vector2(u0, h), n)


func _tri_uv(a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, n: Vector3) -> void:
	# Godot's front faces wind clockwise; keep the winding in step with the normal.
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b; b = c; c = t
		var tu := ub; ub = uc; uc = tu
	_walls.set_normal(n)
	for pair in [[a, ua], [b, ub], [c, uc]]:
		_walls.set_uv(pair[1])
		_walls.add_vertex(pair[0])


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b; b = c; c = t
	st.set_color(col)
	st.set_normal(n)
	for p in [a, b, c]:
		st.add_vertex(p)


## A band of tiles sloping up from every eave, closing on a flat top. The
## inner outline is each wall line moved inwards by the band width; a width
## that makes it fold over itself is too wide, so narrower ones are tried.
func _roof_hip(outer: PackedVector2Array, holes: Array[PackedVector2Array], h: float, col: Color, party: Array) -> void:
	for w in roof_bands:
		var inner_outer := _inset(outer, w, party)
		if inner_outer.is_empty() or not _contained(inner_outer, outer):
			continue
		var inner_holes: Array[PackedVector2Array] = []
		var ok := true
		for hole in holes:
			var ih := _inset(hole, w, [])
			if ih.is_empty() or not _contained(ih, outer):
				ok = false
				break
			inner_holes.append(ih)
		if not ok:
			continue
		var top := h + w * roof_slope
		var rings: Array[PackedVector2Array] = [outer]
		rings.append_array(holes)
		var insets: Array[PackedVector2Array] = [inner_outer]
		insets.append_array(inner_holes)
		for r in rings.size():
			var o: PackedVector2Array = rings[r]
			var q: PackedVector2Array = insets[r]
			for i in o.size():
				var j := (i + 1) % o.size()
				var a := Vector3(o[i].x, h, o[i].y)
				var b := Vector3(o[j].x, h, o[j].y)
				var c := Vector3(q[j].x, top, q[j].y)
				var d := Vector3(q[i].x, top, q[i].y)
				var n := (b - a).cross(d - a).normalized()
				if n.y < 0.0:
					n = -n
				var shade := col.lerp(col.lightened(0.15), clampf(n.dot(Vector3(0.4, 0.6, 0.6).normalized()), 0.0, 1.0) * 0.3)
				_tri(_solid, a, b, c, n, shade.srgb_to_linear())
				_tri(_solid, a, c, d, n, shade.srgb_to_linear())
		_roof_flat(inner_outer, inner_holes, top, col.darkened(0.05))
		roofs_hipped += 1
		return
	_roof_flat(outer, holes, h, col)


func _roof_flat(outer: PackedVector2Array, holes: Array[PackedVector2Array], y: float, col: Color) -> void:
	var poly := _with_holes(outer, holes)
	if Geometry2D.triangulate_polygon(poly).is_empty():
		poly = outer
	_flat(_solid, poly, y, col, Vector3.UP)


## Each edge pushed to its left — by `w`, or not at all on a shared wall, so
## the roof rises straight from it like a gable — with corners where the moved
## lines meet. Empty if the result folds over itself.
func _inset(ring: PackedVector2Array, w: float, party: Array) -> PackedVector2Array:
	var n := ring.size()
	var out := PackedVector2Array()
	for i in n:
		var p := ring[(i - 1 + n) % n]
		var a := ring[i]
		var q := ring[(i + 1) % n]
		var d1 := (a - p).normalized()
		var d2 := (q - a).normalized()
		var n1 := Vector2(-d1.y, d1.x)
		var n2 := Vector2(-d2.y, d2.x)
		var w1 := 0.0 if party.size() == n and party[(i - 1 + n) % n] else w
		var w2 := 0.0 if party.size() == n and party[i] else w
		# x . n1 = w1 and x . n2 = w2
		var det := n1.x * n2.y - n1.y * n2.x
		var x: Vector2
		if absf(det) < 0.05:
			if absf(w1 - w2) > 0.01 or n1.dot(n2) < 0.0:
				return PackedVector2Array()   # straight on, but one side moves and one not
			x = n1 * w1
		else:
			x = Vector2((w1 * n2.y - w2 * n1.y) / det, (n1.x * w2 - n2.x * w1) / det)
		if x.length() > w * 3.0:
			return PackedVector2Array()   # a sharp spike: the miter would run away
		out.append(a + x)
	if (_area(out) > 0.0) != (_area(ring) > 0.0) or absf(_area(out)) < 1.0:
		return PackedVector2Array()
	for i in n:
		for j in range(i + 2, n):
			if i == 0 and j == n - 1:
				continue
			if Geometry2D.segment_intersects_segment(out[i], out[(i + 1) % n], out[j], out[(j + 1) % n]) != null:
				return PackedVector2Array()
	return out


## Whether every point of `inner` lies inside `outer` (the building footprint).
func _contained(inner: PackedVector2Array, outer: PackedVector2Array) -> bool:
	for p in inner:
		if not Geometry2D.is_point_in_polygon(p, outer):
			return false
	return true


## Battlements along the top of the Rocca's walls.
func _merlons(ring: PackedVector2Array, h: float) -> void:
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var len := a.distance_to(b)
		if len < 2.0:
			continue
		var d := (b - a) / len
		var n := Vector2(d.y, -d.x)    # outwards
		var t := 0.8
		while t < len - 0.8:
			var c := a + d * t - n * 0.3
			_box2(c, d, 0.5, 0.3, h, h + 1.1, BRICK.darkened(0.05))
			t += 1.8


# --- trees -------------------------------------------------------------------

## DBTR marks where trees stand as areas, not single trees: fill each with
## trees about every 6 m, nudged so they do not line up like a grid.
func _scatter_trees(ring: PackedVector2Array) -> void:
	var lo := ring[0]
	var hi := ring[0]
	for p in ring:
		lo = lo.min(p)
		hi = hi.max(p)
	var step := 6.0
	var x := lo.x + step / 2.0
	while x < hi.x:
		var y := lo.y + step / 2.0
		while y < hi.y:
			var j := Vector2(fposmod(sin(x * 12.9898 + y * 78.233) * 43758.5, 1.0), fposmod(sin(x * 39.34 + y * 11.13) * 23421.6, 1.0))
			var p := Vector2(x, y) + (j - Vector2(0.5, 0.5)) * step * 0.6
			if Geometry2D.is_point_in_polygon(p, ring) and p.distance_to(centre) < radius - 2.0:
				_trees.append(Vector3(p.x, 0.75 + j.x * 0.5, p.y))   # y holds a size factor
			y += step
		x += step


func _plant_trees() -> void:
	if _trees.is_empty():
		return
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.2
	trunk.bottom_radius = 0.28
	trunk.height = 3.0
	var tm := StandardMaterial3D.new()
	tm.albedo_color = Color("#5a4130")
	trunk.material = tm
	var crown := SphereMesh.new()
	crown.radius = 2.8
	crown.height = 5.2
	crown.radial_segments = 12
	crown.rings = 6
	var cm := StandardMaterial3D.new()
	cm.albedo_color = Color("#6f9147")
	cm.roughness = 1.0
	crown.material = cm
	for pair in [[trunk, 1.5], [crown, 5.2]]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = pair[0]
		mm.instance_count = _trees.size()
		for i in _trees.size():
			var t := _trees[i]
			var s := t.y
			mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * s), Vector3(t.x, pair[1] * s, t.z)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		add_child(mmi)


# --- ground and base ---------------------------------------------------------

func _ribbon(line: PackedVector2Array, width: float, y: float, colour: Color) -> void:
	for i in line.size() - 1:
		var d := (line[i + 1] - line[i]).normalized()
		if d == Vector2.ZERO:
			continue
		var side := Vector2(-d.y, d.x) * width / 2.0
		var a := line[i] - d * width / 2.0
		var b := line[i + 1] + d * width / 2.0
		for tri in [[a + side, b + side, b - side], [a + side, b - side, a - side]]:
			var v: Array = []
			for p: Vector2 in tri:
				v.append(Vector3(p.x, y, p.y))
			_tri(_ground, v[0], v[1], v[2], Vector3.UP, colour.srgb_to_linear())


func _flat(st: SurfaceTool, ring: PackedVector2Array, y: float, colour: Color, n: Vector3) -> void:
	var idx := Geometry2D.triangulate_polygon(ring)
	for i in range(0, idx.size(), 3):
		var a := Vector3(ring[idx[i]].x, y, ring[idx[i]].y)
		var b := Vector3(ring[idx[i + 1]].x, y, ring[idx[i + 1]].y)
		var c := Vector3(ring[idx[i + 2]].x, y, ring[idx[i + 2]].y)
		_tri(st, a, b, c, n, colour.srgb_to_linear())


## The round wooden base: the town's ground on top, a dark rim, wood sides.
func _base() -> void:
	_flat(_ground, _circle, 0.0, GROUND, Vector3.UP)
	var rim := 1.2
	for i in _circle.size():
		var a := _circle[i]
		var b := _circle[(i + 1) % _circle.size()]
		var ao := centre + (a - centre) * (radius + rim) / radius
		var bo := centre + (b - centre) * (radius + rim) / radius
		_tri(_ground, Vector3(a.x, 0.0, a.y), Vector3(b.x, 0.0, b.y), Vector3(bo.x, 0.0, bo.y), Vector3.UP, WOOD.darkened(0.3).srgb_to_linear())
		_tri(_ground, Vector3(a.x, 0.0, a.y), Vector3(bo.x, 0.0, bo.y), Vector3(ao.x, 0.0, ao.y), Vector3.UP, WOOD.darkened(0.3).srgb_to_linear())
		var n := Vector3((ao - centre).x, 0.0, (ao - centre).y).normalized()
		var top_a := Vector3(ao.x, 0.0, ao.y)
		var top_b := Vector3(bo.x, 0.0, bo.y)
		var down := Vector3.DOWN * base_depth
		_tri(_ground, top_a, top_b, top_b + down, n, WOOD.srgb_to_linear())
		_tri(_ground, top_a, top_b + down, top_a + down, n, WOOD.srgb_to_linear())


# --- the Baracca monument ----------------------------------------------------

## Three travertine steps, a pedestal, the pilot, and the tall wing behind him.
## Same proportions as in 09, which came from photos.
func _baracca(at: Vector2, facing: Vector2) -> void:
	var n := (facing - at).normalized()
	var u := Vector2(-n.y, n.x)
	var stone := Color("#ddd6c8")
	var steps := [[11.0, 7.5], [9.0, 6.0], [7.0, 4.5]]
	for i in steps.size():
		_box2(at, u, steps[i][0], steps[i][1], i * 0.35, (i + 1) * 0.35, stone.darkened(0.04 * i), n)
	var top := 1.05
	_box2(at + n * 2.5, u, 0.9, 0.9, top, top + 2.8, Color("#e6e0d4"), n)
	_box2(at + n * 2.5, u, 0.45, 0.35, top + 2.8, top + 5.9, Color("#3b4038"), n)
	# The wing: a slanted slab, 1.4 m thick, rising to 25 m.
	var wing := [Vector2(-2.4, top), Vector2(2.4, top), Vector2(1.6, top + 25.0), Vector2(-0.6, top + 22.0)]
	var back := at - n * 0.7
	var col := Color("#e9e4d8").srgb_to_linear()
	var pts_f := []
	var pts_b := []
	for p: Vector2 in wing:
		var g := back + u * p.x
		pts_f.append(Vector3(g.x, p.y, g.y) + Vector3(n.x, 0, n.y) * 0.7)
		pts_b.append(Vector3(g.x, p.y, g.y) - Vector3(n.x, 0, n.y) * 0.7)
	var n3 := Vector3(n.x, 0.0, n.y)
	for face in [[pts_f, n3], [pts_b, -n3]]:
		var pts: Array = face[0]
		_tri(_solid, pts[0], pts[1], pts[2], face[1], col)
		_tri(_solid, pts[0], pts[2], pts[3], face[1], col)
	for i in 4:
		var j := (i + 1) % 4
		var e: Vector3 = pts_f[j] - pts_f[i]
		var side := e.cross(n3).normalized()
		var mid: Vector3 = (pts_f[i] + pts_f[j]) / 2.0 - (pts_f[0] + pts_f[2]) / 2.0
		if side.dot(mid) < 0.0:
			side = -side
		_tri(_solid, pts_f[i], pts_f[j], pts_b[j], side, col.darkened(0.08))
		_tri(_solid, pts_f[i], pts_b[j], pts_b[i], side, col.darkened(0.08))


## A box standing on the table: centre `c`, half-width `hw` along `d`, half-depth
## `hd` across it, from y0 to y1.
func _box2(c: Vector2, d: Vector2, hw: float, hd: float, y0: float, y1: float, col: Color, _n := Vector2.ZERO) -> void:
	var s := Vector2(-d.y, d.x)
	var corners := [c - d * hw - s * hd, c + d * hw - s * hd, c + d * hw + s * hd, c - d * hw + s * hd]
	var lin := col.srgb_to_linear()
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i + 1) % 4]
		var mid := (a + b) / 2.0 - c
		var n := Vector3(mid.x, 0.0, mid.y).normalized()
		_tri(_solid, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y), n, lin)
		_tri(_solid, Vector3(a.x, y0, a.y), Vector3(b.x, y1, b.y), Vector3(a.x, y1, a.y), n, lin)
	var tops := []
	for p: Vector2 in corners:
		tops.append(Vector3(p.x, y1, p.y))
	_tri(_solid, tops[0], tops[1], tops[2], Vector3.UP, lin.lightened(0.05))
	_tri(_solid, tops[0], tops[2], tops[3], Vector3.UP, lin.lightened(0.05))


# --- helpers -----------------------------------------------------------------

func _with_holes(outer: PackedVector2Array, holes: Array[PackedVector2Array]) -> PackedVector2Array:
	var poly := outer.duplicate()
	if _area(poly) < 0.0:
		poly.reverse()
	for hole in holes:
		var hl := hole.duplicate()
		if _area(hl) > 0.0:
			hl.reverse()
		var hi := 0
		for i in hl.size():
			if hl[i].x > hl[hi].x:
				hi = i
		var oi := 0
		for j in poly.size():
			if poly[j].distance_squared_to(hl[hi]) < poly[oi].distance_squared_to(hl[hi]):
				oi = j
		var bridged := poly.slice(0, oi + 1)
		for k in hl.size() + 1:
			bridged.append(hl[(hi + k) % hl.size()])
		bridged.append_array(poly.slice(oi))
		poly = bridged
	return poly


func _area(ring: PackedVector2Array) -> float:
	var s := 0.0
	for i in ring.size():
		s += ring[i].cross(ring[(i + 1) % ring.size()])
	return s / 2.0


func _vertex_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _commit(st: SurfaceTool, mat: Material, shadows: bool) -> void:
	st.set_material(mat)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _make_labels() -> void:
	labels.visible = false
	add_child(labels)
	for name: String in landmarks:
		var l := Label3D.new()
		l.text = name
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		l.fixed_size = true
		l.pixel_size = 0.0012
		l.font_size = 26
		l.outline_size = 8
		l.modulate = Color(0.15, 0.12, 0.1)
		l.outline_modulate = Color(1, 1, 1, 0.8)
		l.position = landmarks[name]
		labels.add_child(l)
