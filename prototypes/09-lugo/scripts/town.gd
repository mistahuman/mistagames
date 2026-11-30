extends Node3D

## Builds the town from an Overpass JSON dump: buildings extruded from their
## footprints, streets as flat ribbons, canals, parks. One mesh and one
## trimesh collider for all the buildings.

const DATA := "res://data/lugo.osm.json"
const M_PER_DEG_LAT := 110_540.0
const M_PER_DEG_LON := 111_320.0

@export var level_height := 3.2
## Used when OSM has no building:levels — almost every building here.
@export var min_levels := 2
@export var max_levels := 4
@export var church_height := 16.0

const ROAD_WIDTH := {
	"primary": 10.0, "secondary": 9.0, "tertiary": 8.0, "unclassified": 6.5,
	"residential": 6.0, "living_street": 5.0, "service": 4.0, "pedestrian": 6.0,
	"footway": 2.5, "cycleway": 2.5, "path": 2.0, "steps": 2.5,
}
const PAVED := ["pedestrian", "footway", "cycleway", "path", "steps", "living_street"]

# Plaster tones of the centre: ochre, brick, pale yellow, cream, faded pink.
const WALLS := [
	Color(0.80, 0.62, 0.40), Color(0.72, 0.42, 0.30), Color(0.86, 0.76, 0.52),
	Color(0.88, 0.83, 0.72), Color(0.82, 0.60, 0.55), Color(0.76, 0.68, 0.56),
]
const ROOF := Color(0.62, 0.34, 0.24)
const ASPHALT := Color(0.40, 0.40, 0.42)
const STONE := Color(0.62, 0.60, 0.56)
const WATER := Color(0.22, 0.40, 0.48)
const GRASS := Color(0.36, 0.50, 0.26)

var origin := Vector2.ZERO        # lon, lat of the bbox centre
var lon_scale := 1.0
var landmarks := {}               # name -> Vector3 (top of the building)
var culverts: Array[PackedVector2Array] = []   # canals under the town, not drawn
var spawn := Vector3.ZERO
var spawn_facing := Vector3.ZERO     # the landmark the player starts looking at
var labels := Node3D.new()

var _road_nodes: PackedVector2Array = []


func _ready() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var bbox: Array = data["bbox"]
	origin = Vector2((bbox[1] + bbox[3]) / 2.0, (bbox[0] + bbox[2]) / 2.0)
	lon_scale = cos(deg_to_rad(origin.y))

	var walls := SurfaceTool.new()
	walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ground := SurfaceTool.new()
	ground.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := PackedVector3Array()

	for e: Dictionary in data["elements"]:
		var tags: Dictionary = e.get("tags", {})
		if tags.has("building"):
			var rings := _rings(e)
			if rings[0].is_empty():
				continue
			var h := _height(e, tags)
			var colour: Color = WALLS[int(e["id"]) % WALLS.size()]
			for outer: PackedVector2Array in rings[0]:
				_building(walls, faces, outer, rings[1], h, colour)
			if tags.has("name"):
				landmarks[tags["name"]] = _centroid(rings[0][0], h)
		elif tags.has("highway"):
			_highway(ground, e, tags)
		elif tags.has("waterway"):
			var line := _project(e["geometry"])
			if tags.get("tunnel", "") == "culvert":
				culverts.append(line)
			else:
				_ribbon(ground, line, 5.0, 0.03, WATER)
		elif tags.get("natural", "") == "water":
			_flat(ground, _project(e["geometry"]), 0.03, WATER)
		elif tags.has("leisure") or tags.has("landuse"):
			_flat(ground, _project(e["geometry"]), 0.01, GRASS)

	_add_mesh(walls, true)
	_add_mesh(ground, false)

	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	add_child(body)

	_make_labels()
	spawn = _pick_spawn("Rocca di Lugo")


# --- projection -------------------------------------------------------------

func to_xz(lon: float, lat: float) -> Vector2:
	return Vector2((lon - origin.x) * M_PER_DEG_LON * lon_scale,
			-(lat - origin.y) * M_PER_DEG_LAT)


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


## Joins way fragments end to end into closed rings. Unclosable leftovers are dropped.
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


# --- buildings --------------------------------------------------------------

func _height(e: Dictionary, tags: Dictionary) -> float:
	if tags.has("height"):
		return float(tags["height"])
	if tags.has("building:levels"):
		return float(tags["building:levels"]) * level_height + 1.0
	match tags["building"]:
		"church", "cathedral", "chapel":
			return church_height
		"garage", "garages", "shed", "roof", "kiosk":
			return 3.0
	var levels := min_levels + int(e["id"]) % (max_levels - min_levels + 1)
	return levels * level_height + 1.0


func _building(st: SurfaceTool, faces: PackedVector3Array, outer: PackedVector2Array,
		holes: Array[PackedVector2Array], h: float, colour: Color) -> void:
	if outer.size() < 3:
		return
	var inside: Array[PackedVector2Array] = []
	for hole in holes:
		if Geometry2D.is_point_in_polygon(hole[0], outer):
			inside.append(hole)
	_walls(st, faces, outer, h, colour, false)
	for hole in inside:
		_walls(st, faces, hole, h, colour, true)
	var roof := _with_holes(outer, inside)
	var idx := Geometry2D.triangulate_polygon(roof)
	if idx.is_empty():
		roof = outer
		idx = Geometry2D.triangulate_polygon(roof)
	st.set_color(ROOF)
	st.set_normal(Vector3.UP)
	for i in idx:
		var v := Vector3(roof[i].x, h, roof[i].y)
		st.add_vertex(v)
		faces.append(v)


func _walls(st: SurfaceTool, faces: PackedVector3Array, ring: PackedVector2Array,
		h: float, colour: Color, courtyard: bool) -> void:
	var ccw := _area(ring) > 0.0
	if courtyard:
		ccw = not ccw
	st.set_color(colour)
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var d := b - a
		var n := Vector2(d.y, -d.x) if ccw else Vector2(-d.y, d.x)
		st.set_normal(Vector3(n.x, 0.0, n.y).normalized())
		var a0 := Vector3(a.x, 0.0, a.y)
		var b0 := Vector3(b.x, 0.0, b.y)
		var a1 := Vector3(a.x, h, a.y)
		var b1 := Vector3(b.x, h, b.y)
		for v in [a0, b0, b1, a0, b1, a1]:
			st.add_vertex(v)
			faces.append(v)


## Cuts each hole into the outline through a zero-width slit, so plain ear
## clipping can triangulate a roof with a courtyard.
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


func _centroid(ring: PackedVector2Array, h: float) -> Vector3:
	var c := Vector2.ZERO
	for p in ring:
		c += p
	c /= ring.size()
	return Vector3(c.x, h, c.y)


# --- ground -----------------------------------------------------------------

func _highway(st: SurfaceTool, e: Dictionary, tags: Dictionary) -> void:
	var kind: String = tags["highway"]
	if not ROAD_WIDTH.has(kind) or tags.get("tunnel", "no") != "no":
		return
	var line := _project(e["geometry"])
	var colour := STONE if kind in PAVED else ASPHALT
	var y := 0.05 if kind in PAVED else 0.04
	if tags.get("area", "") == "yes":
		_flat(st, _open(line), y, colour)
	else:
		_ribbon(st, line, ROAD_WIDTH[kind], y, colour)
	if kind != "footway" and kind != "cycleway":
		_road_nodes.append_array(line)


## A flat strip along a polyline; each segment is stretched by half a width at
## both ends so corners do not show gaps.
func _ribbon(st: SurfaceTool, line: PackedVector2Array, width: float, y: float, colour: Color) -> void:
	st.set_color(colour)
	st.set_normal(Vector3.UP)
	for i in line.size() - 1:
		var d := (line[i + 1] - line[i]).normalized()
		if d == Vector2.ZERO:
			continue
		var side := Vector2(-d.y, d.x) * width / 2.0
		var a := line[i] - d * width / 2.0
		var b := line[i + 1] + d * width / 2.0
		var q := [a + side, b + side, b - side, a + side, b - side, a - side]
		for p: Vector2 in q:
			st.add_vertex(Vector3(p.x, y, p.y))


func _flat(st: SurfaceTool, ring: PackedVector2Array, y: float, colour: Color) -> void:
	ring = _open(ring)
	var idx := Geometry2D.triangulate_polygon(ring)
	st.set_color(colour)
	st.set_normal(Vector3.UP)
	for i in idx:
		st.add_vertex(Vector3(ring[i].x, y, ring[i].y))


func _add_mesh(st: SurfaceTool, shadows: bool) -> void:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.9
	st.set_material(mat)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


# --- orientation ------------------------------------------------------------

func _make_labels() -> void:
	labels.visible = false
	add_child(labels)
	for name: String in landmarks:
		var l := Label3D.new()
		l.text = name
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		l.fixed_size = true
		l.pixel_size = 0.0015
		l.font_size = 24
		l.outline_size = 8
		l.position = landmarks[name] + Vector3.UP * 3.0
		labels.add_child(l)


## The street node closest to a landmark: outside every building by construction.
func _pick_spawn(landmark: String) -> Vector3:
	var target := Vector2.ZERO
	if landmarks.has(landmark):
		var t: Vector3 = landmarks[landmark]
		target = Vector2(t.x, t.z)
		spawn_facing = Vector3(t.x, 1.0, t.z)
	var best := Vector2.ZERO
	var best_d := INF
	for p in _road_nodes:
		var d := p.distance_squared_to(target)
		if d < best_d:
			best_d = d
			best = p
	return Vector3(best.x, 1.0, best.y)
