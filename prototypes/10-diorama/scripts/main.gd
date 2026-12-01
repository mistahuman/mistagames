extends Node3D

## A table, a warm afternoon light, the diorama on top, and a camera to turn it.

const Diorama := preload("res://scripts/diorama.gd")
const Rig := preload("res://scripts/rig.gd")

var diorama: Node3D
var rig: Node3D
var hud := Label.new()
var debug := true


func _ready() -> void:
	_light()
	_table()
	diorama = Diorama.new()
	add_child(diorama)
	rig = Rig.new()
	rig.position = Vector3(diorama.centre.x, 0.0, diorama.centre.y)
	rig.bounds = diorama.radius
	rig.centre = diorama.centre
	add_child(rig)

	var layer := CanvasLayer.new()
	hud.position = Vector2(12.0, 8.0)
	hud.add_theme_color_override("font_color", Color(0.15, 0.12, 0.1))
	hud.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.7))
	hud.add_theme_constant_override("outline_size", 5)
	layer.add_child(hud)
	add_child(layer)
	_maybe_screenshot()


func _light() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#c9d6dc")
	sky_mat.sky_horizon_color = Color("#efe6d8")
	sky_mat.ground_horizon_color = Color("#efe6d8")
	sky_mat.ground_bottom_color = Color("#8a7b6a")
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#2b2724")
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	env.ssao_radius = 2.5
	env.ssao_intensity = 2.2
	env.glow_enabled = true
	env.glow_intensity = 0.3
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, -50.0, 0.0)
	sun.light_color = Color("#fff1dc")
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.directional_shadow_max_distance = 1200.0
	add_child(sun)


## A dark wooden table under the model, so it reads as an object, not a world.
func _table() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(3000.0, 3000.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#3a2e26")
	mat.roughness = 0.7
	plane.material = mat
	var table := MeshInstance3D.new()
	table.mesh = plane
	table.position = Vector3(170.0, -7.0, 40.0)
	add_child(table)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("labels"):
		diorama.labels.visible = not diorama.labels.visible
	elif event.is_action_pressed("debug"):
		debug = not debug
	elif event.is_action_pressed("reset"):
		rig.reset()


func _process(_delta: float) -> void:
	if not debug:
		hud.text = ""
		return
	hud.text = "left drag turn · right drag pan · wheel zoom · WASD pan · Q/E turn · R/F tilt · L names · Home reset · Tab hide\n%d fps · %d volumes · %d hip roofs" % [
		Engine.get_frames_per_second(), diorama.volume_count, diorama.roofs_hipped]


## `godot --path . -- --shot=out.png [--yaw=d] [--pitch=d] [--dist=m] [--focus=x,z] [--labels]`
func _maybe_screenshot() -> void:
	var shot := ""
	for arg in OS.get_cmdline_user_args():
		var v := arg.split("=")
		match v[0]:
			"--shot": shot = v[1]
			"--yaw": rig.yaw = float(v[1])
			"--pitch": rig.pitch = float(v[1])
			"--dist": rig.distance = float(v[1])
			"--focus":
				var f := v[1].split_floats(",")
				rig.position = Vector3(f[0], 0.0, f[1])
			"--labels": diorama.labels.visible = true
			"--nohud": debug = false
	if shot.is_empty():
		return
	print("%d volumes, %d hip roofs, %d landmarks" % [diorama.volume_count, diorama.roofs_hipped, diorama.landmarks.size()])
	for n in diorama.landmarks:
		print("  ", n, " ", diorama.landmarks[n])
	for i in 40:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(shot)
	get_tree().quit()
