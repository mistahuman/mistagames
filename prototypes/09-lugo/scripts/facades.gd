extends RefCounted

## Builds façades with real relief from hand-written descriptions
## (data/facades.json), one per stretch of wall. Each description is read off a
## photo of the real building: storeys, windows, shutters, porticoes, pilasters,
## cornices, colours. The stretch of OSM wall it covers is skipped by town.gd.
##
## Coordinates inside a façade: s = metres along it from `from`, y = metres up,
## o = metres out from the wall line (negative goes into the building).

const LIT := Color(1.0, 0.72, 0.42)

var night := true
var lines: Array = []        # [from: Vector2, to: Vector2] per façade
var heights := {}            # OSM id (String) -> building height override
var monuments: Array = []

var _wall := SurfaceTool.new()
var _glass := SurfaceTool.new()
var _lit := SurfaceTool.new()
var _faces: PackedVector3Array

var _a := Vector3.ZERO
var _u := Vector3.RIGHT
var _n := Vector3.BACK
var _len := 0.0
var _seed := 0


func load_specs(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	for f: Dictionary in data["facades"]:
		lines.append([_v2(f["from"]), _v2(f["to"])])
		if f.has("osm_id") and f.has("building_height"):
			heights[str(f["osm_id"])] = float(f["building_height"])
	monuments = data.get("monuments", [])
	return data["facades"]


## True when a wall segment lies along one of the described façades.
func covers(a: Vector2, b: Vector2) -> bool:
	for line: Array in lines:
		var p: Vector2 = line[0]
		var q: Vector2 = line[1]
		var dir := (q - p).normalized()
		var length := p.distance_to(q)
		var ok := true
		for pt in [a, b]:
			var rel: Vector2 = pt - p
			var along := rel.dot(dir)
			if absf(rel.cross(dir)) > 0.8 or along < -0.8 or along > length + 0.8:
				ok = false
		if ok:
			return true
	return false


func build(specs: Array, parent: Node3D, faces: PackedVector3Array) -> void:
	_faces = faces
	for st in [_wall, _glass, _lit]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f: Dictionary in specs:
		_facade(f)
	for m: Dictionary in monuments:
		_baracca(m)
	var wall_mat := StandardMaterial3D.new()
	wall_mat.vertex_color_use_as_albedo = true
	wall_mat.vertex_color_is_srgb = true
	wall_mat.roughness = 0.9
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.03, 0.035, 0.04)
	glass_mat.roughness = 0.15
	var lit_mat := StandardMaterial3D.new()
	lit_mat.albedo_color = Color(0.03, 0.035, 0.04) if not night else Color(0.2, 0.15, 0.1)
	lit_mat.roughness = 0.15
	if night:
		lit_mat.emission_enabled = true
		lit_mat.emission = LIT
		lit_mat.emission_energy_multiplier = 2.5
	for pair in [[_wall, wall_mat], [_glass, glass_mat], [_lit, lit_mat]]:
		var st: SurfaceTool = pair[0]
		(pair[1] as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
		st.set_material(pair[1])
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		parent.add_child(mi)


# --- one façade --------------------------------------------------------------

func _facade(f: Dictionary) -> void:
	var p := _v2(f["from"])
	var q := _v2(f["to"])
	var facing := _v2(f["facing"])
	_len = p.distance_to(q)
	var d := (q - p) / _len
	var n := Vector2(-d.y, d.x)
	if n.dot(facing - (p + q) / 2.0) < 0.0:
		n = -n
	_a = Vector3(p.x, 0.0, p.y)
	_u = Vector3(d.x, 0.0, d.y)
	_n = Vector3(n.x, 0.0, n.y)
	_seed = hash(f.get("name", ""))
	if OS.has_environment("FACADE_DEBUG"):
		print("%s: a=%s u=%s n=%s len=%.1f p(0,10,0)=%s" % [f.get("name"), _a, _u, _n, _len, _p(0, 10, 0)])

	var plaster := _c(f["plaster"])
	var trim := _c(f.get("trim", f["plaster"]))
	var portico: Dictionary = f.get("portico", {})
	var base := 0.0
	if portico:
		_portico(portico, plaster, trim)
		base = float(portico["height"])

	# The wall itself. `walls` overrides the default full rectangle, for fronts
	# that are not one flat rectangle (a church with a narrower upper order).
	var rects: Array = f.get("walls", [[0.0, _len, base, float(f["height"])]])
	for r: Array in rects:
		var col := _c(r[4]) if r.size() > 4 else plaster
		_rect(r[0], r[1], maxf(r[2], base), r[3], 0.0, col, true)
	for o: Dictionary in f.get("outlines", []):
		_outline(o["points"], float(o.get("proud", 0.3)), _c(o.get("color", f["plaster"])))
	for b: Dictionary in f.get("bands", []):
		var s0 := float(b.get("s0", 0.0))
		var s1 := float(b.get("s1", _len))
		var y := float(b["y"])
		_box(s0, s1, y, y + float(b.get("h", 0.25)), 0.0, float(b.get("proud", 0.1)), _c(b.get("color", f.get("trim", f["plaster"]))))
	for pl: Dictionary in f.get("pilasters", []):
		var w := float(pl.get("w", 0.6)) / 2.0
		for s in pl["at"]:
			_box(s - w, s + w, float(pl["y0"]), float(pl["y1"]), 0.0, float(pl.get("proud", 0.15)), _c(pl.get("color", f.get("trim", f["plaster"]))))
	for row: Dictionary in f.get("rows", []):
		_row(row, plaster, trim, float(row.get("o", 0.0)))
	if f.has("eave"):
		_eave(f["eave"], float(f["height"]))
	for pin: Array in f.get("pinnacles", []):
		_pinnacle(pin[0], pin[1], pin[2], trim)


## A row of openings on the wall plane at offset `o`. Positions are either
## `at` (list of s) or `count` spread evenly over [s0, s1].
func _row(row: Dictionary, plaster: Color, trim: Color, o: float) -> void:
	var xs: Array = row.get("at", [])
	if xs.is_empty():
		var s0 := float(row.get("s0", 0.0))
		var s1 := float(row.get("s1", _len))
		var count := int(row["count"])
		for i in count:
			xs.append(s0 + (s1 - s0) * (i + 0.5) / count)
	var kind: String = row["type"]
	var w := float(row.get("w", 1.0))
	var h := float(row.get("h", 1.6))
	var y := float(row["y"])
	var frame := _c(row["frame"]) if row.has("frame") else trim
	for i in xs.size():
		var s := float(xs[i])
		var lit := hash([_seed, s, y]) % 100 < int(row.get("lit", 35))
		match kind:
			"window":
				var shutters: String = row.get("shutters", "")
				if shutters == "mixed":
					shutters = "closed" if hash([_seed, s, y, 7]) % 100 < 30 else "open"
				_window(s, y, w, h, o, frame, row, shutters, lit and shutters != "closed")
			"door":
				_opening(s, y, w, h, o, frame, float(row.get("frame_w", 0.15)), _c(row.get("color", "#2a1a10")), bool(row.get("arch", false)), false)
			"shop":
				_opening(s, y, w, h, o, frame, 0.12, Color(), bool(row.get("arch", false)), night)
			"arched_window":
				_opening(s, y, w, h, o, frame, float(row.get("frame_w", 0.2)), Color(), true, lit)
			"niche":
				_opening(s, y, w, h, o, frame, 0.15, plaster.darkened(0.45), true, false)
				_box(s - w * 0.22, s + w * 0.22, y + 0.15, y + h * 0.8, o, o + 0.25, _c(row.get("statue", "#e8e4dc")))
			"panel":
				_frame(s, y, w, h, o, frame, 0.12, 0.05)
			"oculus":
				_disc(s, y, w / 2.0, o, frame, 0.18, bool(row.get("glass", true)))


func _window(s: float, y: float, w: float, h: float, o: float, frame: Color, row: Dictionary,
		shutters: String, lit: bool) -> void:
	var hw := w / 2.0
	var fw := float(row.get("frame_w", 0.12))
	_glass_quad(s - hw, s + hw, y, y + h, o - 0.12, lit)
	_reveal(s - hw, s + hw, y, y + h, o, o - 0.12, frame.darkened(0.2))
	_frame(s, y, w, h, o, frame, fw, 0.06)
	_box(s - hw - fw - 0.05, s + hw + fw + 0.05, y - 0.12, y, o, o + 0.14, frame)   # sill
	match row.get("head", ""):
		"cornice":
			_box(s - hw - fw - 0.1, s + hw + fw + 0.1, y + h + fw, y + h + fw + 0.18, o, o + 0.16, frame)
		"pediment":
			_box(s - hw - fw - 0.1, s + hw + fw + 0.1, y + h + fw, y + h + fw + 0.14, o, o + 0.16, frame)
			_tri(s - hw - fw - 0.1, s + hw + fw + 0.1, y + h + fw + 0.14, 0.45, o + 0.12, frame)
	var shutter := _c(row.get("shutter_color", "#294a36"))
	if shutters == "open":
		_slats(s - hw - fw - w / 2.0, s - hw - fw, y, y + h, o + 0.03, shutter)
		_slats(s + hw + fw, s + hw + fw + w / 2.0, y, y + h, o + 0.03, shutter)
	elif shutters == "closed":
		_slats(s - hw, s + hw, y, y + h, o - 0.06, shutter)


func _opening(s: float, y: float, w: float, h: float, o: float, frame: Color, fw: float,
		fill: Color, arch: bool, lit: bool) -> void:
	var hw := w / 2.0
	var depth := 0.2
	if fill == Color():
		_glass_quad(s - hw, s + hw, y, y + h, o - depth, lit)
	else:
		_rect(s - hw, s + hw, y, y + h, o - depth, fill, false)
	_reveal(s - hw, s + hw, y, y + h, o, o - depth, frame.darkened(0.25))
	_frame(s, y, w, h, o, frame, fw, 0.06)
	if arch:
		# A round head: the opening continues as a half disc, framed by a ring.
		var cy := y + h
		var steps := 12
		for i in steps:
			var t0 := PI * i / steps
			var t1 := PI * (i + 1) / steps
			var a0 := Vector2(cos(t0), sin(t0))
			var a1 := Vector2(cos(t1), sin(t1))
			_quad(_p(s + a0.x * hw, cy + a0.y * hw, o + 0.06), _p(s + a1.x * hw, cy + a1.y * hw, o + 0.06),
					_p(s + a1.x * (hw + fw), cy + a1.y * (hw + fw), o + 0.06),
					_p(s + a0.x * (hw + fw), cy + a0.y * (hw + fw), o + 0.06), _n, frame, false)
			var tri := [_p(s, cy, o - depth), _p(s + a0.x * hw, cy + a0.y * hw, o - depth), _p(s + a1.x * hw, cy + a1.y * hw, o - depth)]
			if fill == Color():
				_tri3(tri[0], tri[1], tri[2], _n, Color.WHITE, _lit if lit else _glass)
			else:
				_tri3(tri[0], tri[1], tri[2], _n, fill)


# --- portico -----------------------------------------------------------------

func _portico(p: Dictionary, plaster: Color, trim: Color) -> void:
	var height := float(p["height"])
	var depth := float(p["depth"])
	var count := int(p["arches"])
	var pier := float(p.get("pier", 0.6))
	var spring := float(p.get("spring", 2.2))
	var thick := 0.5
	var bay := _len / count
	var back := _c(p.get("back", "#d8cdb8"))
	var pier_col := _c(p["pier_color"]) if p.has("pier_color") else plaster

	for k in count + 1:
		var s := k * bay
		var s0 := maxf(0.0, s - pier / 2.0)
		var s1 := minf(_len, s + pier / 2.0)
		_box(s0, s1, 0.0, height, -thick, 0.0, pier_col, true)
		_box(s0 - 0.05, s1 + 0.05, 0.0, 0.35, -thick - 0.05, 0.05, plaster.darkened(0.35))   # pier base
		_box(s0 - 0.06, s1 + 0.06, spring - 0.18, spring, -thick - 0.04, 0.06, trim)       # impost
	# Spandrels and soffits: for each bay, vertical strips from the arch curve
	# up to the portico height, on the front face, plus the curved underside.
	for k in count:
		var c := (k + 0.5) * bay
		var r := (bay - pier) / 2.0
		var steps := 14
		for i in steps:
			var x0 := c - r + 2.0 * r * i / steps
			var x1 := c - r + 2.0 * r * (i + 1) / steps
			var y0 := spring + sqrt(maxf(0.0, r * r - (x0 - c) * (x0 - c)))
			var y1 := spring + sqrt(maxf(0.0, r * r - (x1 - c) * (x1 - c)))
			_quad(_p(x0, y0, 0.0), _p(x1, y1, 0.0), _p(x1, height, 0.0), _p(x0, height, 0.0), _n, plaster, false)
			_quad(_p(x0, y0, -thick), _p(x1, y1, -thick), _p(x1, y1, 0.0), _p(x0, y0, 0.0), Vector3.DOWN, plaster.darkened(0.15), false)
			# A trim band following the arch.
			_quad(_p(x0, y0, 0.03), _p(x1, y1, 0.03), _p(x1, y1 + 0.22, 0.03), _p(x0, y0 + 0.22, 0.03), _n, trim, false)
	# Ceiling, back wall, ends, floor.
	_quad(_p(0.0, height, -depth), _p(_len, height, -depth), _p(_len, height, -thick), _p(0.0, height, -thick), Vector3.DOWN, plaster.darkened(0.25), false)
	_rect(0.0, _len, 0.0, height, -depth, back, true)
	_quad(_p(0.0, 0.0, -depth), _p(0.0, 0.0, 0.0), _p(0.0, height, 0.0), _p(0.0, height, -depth), _u, plaster, true)
	_quad(_p(_len, 0.0, 0.0), _p(_len, 0.0, -depth), _p(_len, height, -depth), _p(_len, height, 0.0), -_u, plaster, true)
	_quad(_p(0.0, 0.06, -depth), _p(_len, 0.06, -depth), _p(_len, 0.06, 0.0), _p(0.0, 0.06, 0.0), Vector3.UP, _c(p.get("floor", "#9c958a")), false)
	# What is under the portico: shop windows and doors on the back wall, one per bay.
	var shops: Array = p.get("shops", [])
	for k in count:
		var kind: String = shops[k % shops.size()] if not shops.is_empty() else "shop"
		var c := (k + 0.5) * bay
		var w := minf(bay - pier - 0.6, 2.6) if kind == "shop" else 1.3
		var frame: String = p.get("shop_frame", "#3a3630")
		_row({"type": kind, "y": 0.0, "at": [c], "w": w, "h": minf(height - 0.8, 2.6), "frame": frame},
				back, _c(frame), -depth)


# --- monument ---------------------------------------------------------------

## The Baracca monument: a stepped travertine platform, the pilot on a
## pedestal, and the tall wing behind him. Proportions from the photos.
func _baracca(m: Dictionary) -> void:
	var c := _v2(m["at"])
	var n := (_v2(m["facing"]) - c).normalized()
	_n = Vector3(n.x, 0.0, n.y)
	_u = Vector3(-n.y, 0.0, n.x)
	_a = Vector3(c.x, 0.0, c.y)
	var stone := Color("#ddd6c8")
	var steps := [[11.0, 7.5], [9.0, 6.0], [7.0, 4.5]]
	for i in steps.size():
		var w: float = steps[i][0]
		var dpt: float = steps[i][1]
		_box(-w, w, i * 0.35, (i + 1) * 0.35, -dpt, dpt, stone.darkened(0.04 * i), true)
	var top := 1.05
	_box(-0.9, 0.9, top, top + 2.8, 1.6, 3.4, Color("#e6e0d4"), true)          # pedestal
	_box(-0.45, 0.45, top + 2.8, top + 5.9, 2.15, 2.85, Color("#3b4038"))       # the pilot
	_box(-0.3, 0.3, top + 5.9, top + 6.4, 2.25, 2.75, Color("#3b4038"))         # head
	_a -= _n * 0.7
	_outline([[-2.4, top], [2.4, top], [1.6, top + 25.0], [-0.6, top + 22.0]], 1.4, Color("#e9e4d8"))


# --- eave and roof -----------------------------------------------------------

func _eave(e: Dictionary, h: float) -> void:
	var proud := float(e.get("proud", 0.8))
	var rise := float(e.get("rise", 1.4))
	var back := float(e.get("depth", 3.5))
	var wood := _c(e.get("color", "#4a3526"))
	var tiles := _c(e.get("tiles", "#9a5a3e"))
	_box(0.0, _len, h - 0.25, h, 0.0, proud, wood)
	_quad(_p(-0.3, h, proud), _p(_len + 0.3, h, proud), _p(_len + 0.3, h + rise, -back), _p(-0.3, h + rise, -back),
			(_n * rise + Vector3.UP * (proud + back)).normalized(), tiles, false)


func _pinnacle(s: float, y: float, h: float, col: Color) -> void:
	var r := 0.35
	var top := _p(s, y + h, 0.0)
	var c := [_p(s - r, y, -r), _p(s + r, y, -r), _p(s + r, y, r), _p(s - r, y, r)]
	for i in 4:
		var a: Vector3 = c[i]
		var b: Vector3 = c[(i + 1) % 4]
		var nrm := (a + b) / 2.0 - _p(s, y, 0.0)
		_tri3(a, b, top, nrm.normalized(), col)


# --- primitives in façade space ----------------------------------------------

func _p(s: float, y: float, o: float) -> Vector3:
	return _a + _u * s + Vector3.UP * y + _n * o


func _rect(s0: float, s1: float, y0: float, y1: float, o: float, col: Color, collide: bool) -> void:
	_quad(_p(s0, y0, o), _p(s1, y0, o), _p(s1, y1, o), _p(s0, y1, o), _n, col, collide)


func _box(s0: float, s1: float, y0: float, y1: float, o0: float, o1: float, col: Color, collide := false) -> void:
	_quad(_p(s0, y0, o1), _p(s1, y0, o1), _p(s1, y1, o1), _p(s0, y1, o1), _n, col, collide)
	_quad(_p(s0, y1, o0), _p(s1, y1, o0), _p(s1, y1, o1), _p(s0, y1, o1), Vector3.UP, col, false)
	_quad(_p(s0, y0, o0), _p(s1, y0, o0), _p(s1, y0, o1), _p(s0, y0, o1), Vector3.DOWN, col.darkened(0.2), false)
	_quad(_p(s0, y0, o0), _p(s0, y0, o1), _p(s0, y1, o1), _p(s0, y1, o0), -_u, col.darkened(0.08), collide)
	_quad(_p(s1, y0, o1), _p(s1, y0, o0), _p(s1, y1, o0), _p(s1, y1, o1), _u, col.darkened(0.08), collide)


func _frame(s: float, y: float, w: float, h: float, o: float, col: Color, fw: float, proud: float) -> void:
	var hw := w / 2.0
	_box(s - hw - fw, s - hw, y, y + h, o, o + proud, col)
	_box(s + hw, s + hw + fw, y, y + h, o, o + proud, col)
	_box(s - hw - fw, s + hw + fw, y + h, y + h + fw, o, o + proud, col)
	_box(s - hw - fw, s + hw + fw, y - fw * 0.5, y, o, o + proud, col)


## The inner sides of a recessed opening, from the wall face back to the glass.
func _reveal(s0: float, s1: float, y0: float, y1: float, o0: float, o1: float, col: Color) -> void:
	_quad(_p(s0, y0, o1), _p(s0, y0, o0), _p(s0, y1, o0), _p(s0, y1, o1), _u, col, false)
	_quad(_p(s1, y0, o0), _p(s1, y0, o1), _p(s1, y1, o1), _p(s1, y1, o0), -_u, col, false)
	_quad(_p(s0, y1, o1), _p(s0, y1, o0), _p(s1, y1, o0), _p(s1, y1, o1), Vector3.DOWN, col.darkened(0.3), false)
	_quad(_p(s0, y0, o0), _p(s0, y0, o1), _p(s1, y0, o1), _p(s1, y0, o0), Vector3.UP, col, false)


func _glass_quad(s0: float, s1: float, y0: float, y1: float, o: float, lit: bool) -> void:
	var st := _lit if lit else _glass
	_tri3(_p(s0, y0, o), _p(s1, y0, o), _p(s1, y1, o), _n, Color.WHITE, st)
	_tri3(_p(s0, y0, o), _p(s1, y1, o), _p(s0, y1, o), _n, Color.WHITE, st)
	# Glazing bars: a cross in the frame colour, slightly in front.
	var mid := (s0 + s1) / 2.0
	var my := y0 + (y1 - y0) * 0.62
	_rect(mid - 0.025, mid + 0.025, y0, y1, o + 0.01, Color(0.85, 0.82, 0.76), false)
	_rect(s0, s1, my - 0.025, my + 0.025, o + 0.01, Color(0.85, 0.82, 0.76), false)


func _slats(s0: float, s1: float, y0: float, y1: float, o: float, col: Color) -> void:
	_box(s0, s1, y0, y1, o - 0.03, o + 0.03, col)
	var y := y0 + 0.12
	while y < y1 - 0.1:
		_rect(s0 + 0.04, s1 - 0.04, y, y + 0.03, o + 0.035, col.darkened(0.35), false)
		y += 0.11


func _disc(s: float, y: float, r: float, o: float, col: Color, fw: float, glass: bool) -> void:
	var steps := 20
	for i in steps:
		var t0 := TAU * i / steps
		var t1 := TAU * (i + 1) / steps
		var a0 := Vector2(cos(t0), sin(t0))
		var a1 := Vector2(cos(t1), sin(t1))
		_quad(_p(s + a0.x * r, y + a0.y * r, o + 0.06), _p(s + a1.x * r, y + a1.y * r, o + 0.06),
				_p(s + a1.x * (r + fw), y + a1.y * (r + fw), o + 0.06), _p(s + a0.x * (r + fw), y + a0.y * (r + fw), o + 0.06), _n, col, false)
		if glass:
			_tri3(_p(s, y, o + 0.01), _p(s + a0.x * r, y + a0.y * r, o + 0.01), _p(s + a1.x * r, y + a1.y * r, o + 0.01), _n, Color.WHITE, _glass)


func _tri(s0: float, s1: float, y: float, h: float, o: float, col: Color) -> void:
	_tri3(_p(s0, y, o), _p(s1, y, o), _p((s0 + s1) / 2.0, y + h, o), _n, col)
	_tri3(_p(s0, y, o - 0.12), _p((s0 + s1) / 2.0, y + h, o - 0.12), _p((s0 + s1) / 2.0, y + h, o), Vector3.UP, col)
	_tri3(_p(s1, y, o - 0.12), _p((s0 + s1) / 2.0, y + h, o), _p((s0 + s1) / 2.0, y + h, o - 0.12), Vector3.UP, col)


## A flat shape in façade space ([s, y] points), pushed out by `proud`.
func _outline(points: Array, proud: float, col: Color) -> void:
	var poly := PackedVector2Array()
	for pt: Array in points:
		poly.append(Vector2(pt[0], pt[1]))
	var idx := Geometry2D.triangulate_polygon(poly)
	for i in range(0, idx.size(), 3):
		_tri3(_p(poly[idx[i]].x, poly[idx[i]].y, proud), _p(poly[idx[i + 1]].x, poly[idx[i + 1]].y, proud),
				_p(poly[idx[i + 2]].x, poly[idx[i + 2]].y, proud), _n, col)
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var side := (_u * (b.y - a.y) - Vector3.UP * (b.x - a.x)).normalized()
		_quad(_p(a.x, a.y, 0.0), _p(b.x, b.y, 0.0), _p(b.x, b.y, proud), _p(a.x, a.y, proud), side, col.darkened(0.1), false)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3, col: Color, collide: bool) -> void:
	_tri3(a, b, c, nrm, col)
	_tri3(a, c, d, nrm, col)
	if collide:
		_faces.append_array(PackedVector3Array([a, b, c, a, c, d]))


func _tri3(a: Vector3, b: Vector3, c: Vector3, nrm: Vector3, col: Color, st: SurfaceTool = null) -> void:
	if st == null:
		st = _wall
	st.set_color(col)
	st.set_normal(nrm)
	# Godot's front faces wind clockwise: keep the winding agreeing with the
	# normal, or double-sided lighting flips it and the face goes dark.
	if (b - a).cross(c - a).dot(nrm) > 0.0:
		var t := b
		b = c
		c = t
	for v in [a, b, c]:
		st.add_vertex(v)


func _v2(a: Array) -> Vector2:
	return Vector2(a[0], a[1])


func _c(v) -> Color:
	return Color.html(v) if v is String else Color(v[0], v[1], v[2])
