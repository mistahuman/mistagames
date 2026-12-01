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
## Target width of one window bay on a façade, in metres.
@export var bay_width := 3.4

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
var venues: Array[Dictionary] = []    # {name, kind, pos: Vector3 on the façade, normal: Vector3}
var lamp_count := 0
var spawn_facing := Vector3.ZERO     # the landmark the player starts looking at
var labels := Node3D.new()

var _road_nodes: PackedVector2Array = []
var _wall_segments: Array = []        # [a: Vector2, b: Vector2, outward: Vector2]
var _venue_points: Array = []
var _streets: Array = []              # [line, width] for the lamps         # [name, kind, Vector2]

const FACADE := preload("res://scripts/facade.gdshader")
const Facades := preload("res://scripts/facades.gd")
const FACADES_DATA := "res://data/facades.json"

var night := true                     # set by main before the town is added
var _fac := Facades.new()

## Photo façades, by OSM building name. `courtyard` puts the photo on the inner
## walls only; `tile` is the real size in metres the picture covers, repeated
## along the wall; the building is raised or lowered to the picture's height.
const PHOTOS := {
	"Pavaglione": {"file": "res://photos/pavaglione_arcade.jpg", "tile": Vector2(9.0, 7.5), "courtyard": true},
}
const VENUE_COLOURS := {
	"bar": Color(1.0, 0.25, 0.45), "pub": Color(1.0, 0.55, 0.15),
	"nightclub": Color(0.65, 0.3, 1.0), "cafe": Color(0.3, 0.85, 1.0),
	"restaurant": Color(1.0, 0.85, 0.5), "fast_food": Color(1.0, 0.85, 0.2),
	"ice_cream": Color(0.6, 1.0, 0.8),
}
## Street lamps are not in OSM here; one every this many metres along a street.
@export var lamp_spacing := 28.0


func _ready() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var bbox: Array = data["bbox"]
	origin = Vector2((bbox[1] + bbox[3]) / 2.0, (bbox[0] + bbox[2]) / 2.0)
	lon_scale = cos(deg_to_rad(origin.y))

	_fac.night = night
	var specs := _fac.load_specs(FACADES_DATA)

	var walls := SurfaceTool.new()
	walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ground := SurfaceTool.new()
	ground.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := PackedVector3Array()

	for e: Dictionary in data["elements"]:
		var tags: Dictionary = e.get("tags", {})
		if VENUE_COLOURS.has(tags.get("amenity", "")):
			_venue_points.append([tags.get("name", ""), tags["amenity"], _where(e)])
		if tags.has("building"):
			var rings := _rings(e)
			if rings[0].is_empty():
				continue
			var h := _height(e, tags)
			var colour: Color = WALLS[int(e["id"]) % WALLS.size()]
			var photo := _photo(tags.get("name", ""))
			if photo:
				h = photo["tile"].y
			for outer: PackedVector2Array in rings[0]:
				_building(walls, faces, outer, rings[1], h, colour, float(int(e["id"]) % 9973), photo)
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

	_fac.build(specs, self, faces)
	_add_mesh(walls, true, true)
	_add_photo_meshes()
	_add_mesh(ground, false, false)

	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	add_child(body)

	_make_labels()
	_place_lamps()
	_place_venues()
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
	if _fac.heights.has(str(int(e["id"]))):
		return _fac.heights[str(int(e["id"]))]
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
		holes: Array[PackedVector2Array], h: float, colour: Color, seed: float,
		photo: Dictionary = {}) -> void:
	if outer.size() < 3:
		return
	st.set_uv2(Vector2(seed, 0.0))
	var inside: Array[PackedVector2Array] = []
	for hole in holes:
		if Geometry2D.is_point_in_polygon(hole[0], outer):
			inside.append(hole)
	if photo and not photo["courtyard"]:
		_photo_walls(photo, faces, outer, h, false)
	else:
		_walls(st, faces, outer, h, colour, false)
	for hole in inside:
		if photo:
			_photo_walls(photo, faces, hole, h, true)
		else:
			_walls(st, faces, hole, h, colour, true)
	st.set_uv2(Vector2(seed, 0.0))
	var roof := _with_holes(outer, inside)
	var idx := Geometry2D.triangulate_polygon(roof)
	if idx.is_empty():
		roof = outer
		idx = Geometry2D.triangulate_polygon(roof)
	st.set_color(ROOF)
	st.set_normal(Vector3.UP)
	st.set_uv(Vector2.ZERO)
	st.set_uv2(Vector2(0.0, 1.0))
	for i in idx:
		var v := Vector3(roof[i].x, h, roof[i].y)
		st.add_vertex(v)
		faces.append(v)


func _walls(st: SurfaceTool, faces: PackedVector3Array, ring: PackedVector2Array,
		h: float, colour: Color, courtyard: bool) -> void:
	var ccw := _area(ring) > 0.0
	if courtyard:
		ccw = not ccw
	# Alpha carries the wall height to the façade shader, for the cornice.
	st.set_color(Color(colour, h / 64.0))
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var d := b - a
		var n := Vector2(d.y, -d.x) if ccw else Vector2(-d.y, d.x)
		_wall_segments.append([a, b, n.normalized()])
		if _fac.covers(a, b):
			continue   # a described façade stands here
		st.set_normal(Vector3(n.x, 0.0, n.y).normalized())
		# U counts window bays, rounded so every wall holds whole bays and no
		# window is cut by a corner. Walls too short for one stay blank.
		var bays := roundf(d.length() / bay_width)
		var u0 := 0.0
		var u1 := bays if bays >= 1.0 else 0.2
		var quad := [[a, 0.0, u0], [b, 0.0, u1], [b, h, u1], [a, 0.0, u0], [b, h, u1], [a, h, u0]]
		for q: Array in quad:
			var p: Vector2 = q[0]
			var v := Vector3(p.x, q[1], p.y)
			st.set_uv(Vector2(q[2], q[1]))
			st.add_vertex(v)
			faces.append(v)


## The photo for a building, with its own SurfaceTool, or {} if there is none
## or its file is missing (photos are not committed).
var _photo_meshes := {}

func _photo(name: String) -> Dictionary:
	if not PHOTOS.has(name) or not ResourceLoader.exists(PHOTOS[name]["file"]):
		return {}
	if not _photo_meshes.has(name):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var info: Dictionary = PHOTOS[name].duplicate()
		info["st"] = st
		_photo_meshes[name] = info
	return _photo_meshes[name]


## Walls textured with a photo, tiled along the ring and always read
## left-to-right from the side the wall faces.
func _photo_walls(photo: Dictionary, faces: PackedVector3Array, ring: PackedVector2Array,
		h: float, courtyard: bool) -> void:
	var st: SurfaceTool = photo["st"]
	var tile: Vector2 = photo["tile"]
	var ccw := _area(ring) > 0.0
	if courtyard:
		ccw = not ccw
	var along := 0.0
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var d := b - a
		var n := (Vector2(d.y, -d.x) if ccw else Vector2(-d.y, d.x)).normalized()
		_wall_segments.append([a, b, n])
		var flip := -1.0 if d.dot(Vector2(n.y, -n.x)) < 0.0 else 1.0
		var u0 := flip * along / tile.x
		along += d.length()
		var u1 := flip * along / tile.x
		st.set_normal(Vector3(n.x, 0.0, n.y))
		var quad := [[a, 0.0, u0], [b, 0.0, u1], [b, h, u1], [a, 0.0, u0], [b, h, u1], [a, h, u0]]
		for q: Array in quad:
			var p: Vector2 = q[0]
			var v := Vector3(p.x, q[1], p.y)
			st.set_uv(Vector2(q[2], 1.0 - q[1] / tile.y))
			st.add_vertex(v)
			faces.append(v)


func _add_photo_meshes() -> void:
	for name: String in _photo_meshes:
		var info: Dictionary = _photo_meshes[name]
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = load(info["file"])
		mat.texture_repeat = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.roughness = 0.9
		var st: SurfaceTool = info["st"]
		st.set_material(mat)
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		add_child(mi)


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
		if tags.get("area", "") != "yes":
			_streets.append([line, ROAD_WIDTH[kind]])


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


func _add_mesh(st: SurfaceTool, shadows: bool, facade: bool) -> void:
	if facade:
		var sm := ShaderMaterial.new()
		sm.shader = FACADE
		st.set_material(sm)
	else:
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


# --- night ------------------------------------------------------------------

func _where(e: Dictionary) -> Vector2:
	if e.has("lat"):
		return to_xz(e["lon"], e["lat"])
	var b: Dictionary = e["bounds"]
	return to_xz((b["minlon"] + b["maxlon"]) / 2.0, (b["minlat"] + b["maxlat"]) / 2.0)


## A lamp every `lamp_spacing` metres on one side of each street, alternating
## sides street by street. Lamps closer than half a spacing are merged.
func _place_lamps() -> void:
	var spots: Array[Vector3] = []
	var taken := {}
	var side := 1.0
	for s: Array in _streets:
		var line: PackedVector2Array = s[0]
		var offset: float = s[1] / 2.0 + 0.6
		side = -side
		var carry := lamp_spacing / 2.0
		for i in line.size() - 1:
			var a := line[i]
			var b := line[i + 1]
			var seg := a.distance_to(b)
			if seg < 0.01:
				continue
			var d := (b - a) / seg
			var t := carry
			while t < seg:
				var p := a + d * t + Vector2(-d.y, d.x) * offset * side
				var key := Vector2i(floori(p.x / (lamp_spacing * 0.5)), floori(p.y / (lamp_spacing * 0.5)))
				if not taken.has(key):
					taken[key] = true
					spots.append(Vector3(p.x, 0.0, p.y))
				t += lamp_spacing
			carry = t - seg

	var post := CylinderMesh.new()
	post.top_radius = 0.05
	post.bottom_radius = 0.08
	post.height = 4.5
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.12, 0.12, 0.13)
	post.material = post_mat
	var bulb := SphereMesh.new()
	bulb.radius = 0.22
	bulb.height = 0.44
	var bulb_mat := StandardMaterial3D.new()
	bulb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bulb_mat.albedo_color = Color(1.0, 0.82, 0.55)
	bulb_mat.emission_enabled = true
	bulb_mat.emission = Color(1.0, 0.75, 0.45)
	bulb_mat.emission_energy_multiplier = 4.0
	bulb.material = bulb_mat
	for pair in [[post, 2.25], [bulb, 4.6]]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = pair[0]
		mm.instance_count = spots.size()
		for i in spots.size():
			mm.set_instance_transform(i, Transform3D(Basis(), spots[i] + Vector3.UP * pair[1]))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
	for p in spots:
		var light := OmniLight3D.new()
		light.position = p + Vector3.UP * 4.3
		light.light_color = Color(1.0, 0.72, 0.42)
		light.light_energy = 4.0
		light.omni_range = 16.0
		light.omni_attenuation = 1.4
		light.distance_fade_enabled = true
		light.distance_fade_begin = 70.0
		light.distance_fade_length = 20.0
		add_child(light)
	lamp_count = spots.size()


## Each venue's sign goes on the closest façade, facing the street, with a
## coloured light spilling onto it.
func _place_venues() -> void:
	for v: Array in _venue_points:
		var p: Vector2 = v[2]
		var best := p
		var best_n := Vector2.ZERO
		var best_d := INF
		for seg: Array in _wall_segments:
			var q := Geometry2D.get_closest_point_to_segment(p, seg[0], seg[1])
			var d := q.distance_squared_to(p)
			if d < best_d:
				best_d = d
				best = q
				best_n = seg[2]
		var n := Vector3(best_n.x, 0.0, best_n.y)
		var pos := Vector3(best.x, 3.4, best.y) + n * 0.15
		var colour: Color = VENUE_COLOURS.get(v[1], Color.WHITE)
		var title: String = v[0] if v[0] != "" else String(v[1]).to_upper().replace("_", " ")
		venues.append({"name": title, "kind": v[1], "pos": pos, "normal": n})

		var sign := Label3D.new()
		sign.text = title
		sign.font_size = 64
		sign.pixel_size = 0.014
		sign.outline_size = 0
		sign.modulate = Color(colour.r * 4.0, colour.g * 4.0, colour.b * 4.0)
		sign.shaded = false
		sign.double_sided = false
		add_child(sign)
		sign.position = pos
		if n != Vector3.ZERO:
			sign.look_at(pos - n, Vector3.UP)
		# A lit shop window under the sign: what says "open" from down the street.
		var glass := QuadMesh.new()
		glass.size = Vector2(3.0, 2.3)
		var glass_mat := StandardMaterial3D.new()
		glass_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glass_mat.albedo_color = colour.lerp(Color(1.0, 0.8, 0.55), 0.6) * 1.8
		glass.material = glass_mat
		var window := MeshInstance3D.new()
		window.mesh = glass
		window.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(window)
		window.position = Vector3(pos.x, 1.3, pos.z) - n * 0.1
		if n != Vector3.ZERO:
			window.look_at(window.position - n, Vector3.UP)
		var light := OmniLight3D.new()
		light.position = pos + n * 1.2 - Vector3.UP * 0.8
		light.light_color = colour
		light.light_energy = 3.0
		light.omni_range = 9.0
		light.distance_fade_enabled = true
		light.distance_fade_begin = 120.0
		light.distance_fade_length = 30.0
		add_child(light)
