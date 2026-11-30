extends Node3D

## Sets up sky, sun and ground, builds the town, drops the player at the Rocca.

const Town := preload("res://scripts/town.gd")
const Player := preload("res://scripts/player.gd")

var town: Node3D
var player: CharacterBody3D
var hud := Label.new()
var debug := true


func _ready() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.36, 0.55, 0.80)
	sky_mat.sky_horizon_color = Color(0.78, 0.80, 0.82)
	sky_mat.ground_horizon_color = Color(0.78, 0.80, 0.82)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_density = 0.0005
	env.fog_light_color = Color(0.78, 0.80, 0.82)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 250.0
	add_child(sun)

	var ground_mesh := PlaneMesh.new()
	ground_mesh.size = Vector2(4000.0, 4000.0)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.50, 0.47, 0.40)
	ground_mat.roughness = 1.0
	ground_mesh.material = ground_mat
	var ground := MeshInstance3D.new()
	ground.mesh = ground_mesh
	add_child(ground)
	var floor_body := StaticBody3D.new()
	var floor_col := CollisionShape3D.new()
	floor_col.shape = WorldBoundaryShape3D.new()
	floor_body.add_child(floor_col)
	add_child(floor_body)

	town = Town.new()
	add_child(town)

	player = Player.new()
	add_child(player)
	player.global_position = town.spawn
	if town.spawn_facing != town.spawn:
		player.look_at(town.spawn_facing, Vector3.UP)

	var layer := CanvasLayer.new()
	hud.position = Vector2(12.0, 8.0)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 6)
	layer.add_child(hud)
	add_child(layer)
	_maybe_screenshot()


## `godot --path . -- --shot=out.png [--at=x,y,z] [--look=yaw,pitch] [--labels]`:
## wait for the frame to settle, save it, quit. Position is relative to the
## spawn, angles in degrees. How the town gets checked without a keyboard.
func _maybe_screenshot() -> void:
	var shot := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot="):
			shot = arg.trim_prefix("--shot=")
		elif arg.begins_with("--at="):
			var v := arg.trim_prefix("--at=").split_floats(",")
			player.flying = true
			player.global_position = town.spawn + Vector3(v[0], v[1], v[2])
		elif arg.begins_with("--look="):
			var v := arg.trim_prefix("--look=").split_floats(",")
			player.rotation_degrees.y = v[0]
			player.camera.rotation_degrees.x = v[1]
		elif arg == "--labels":
			town.labels.visible = true
	if shot.is_empty():
		return
	print("spawn %s, %d landmarks, %d culverts" % [town.spawn, town.landmarks.size(), town.culverts.size()])
	for i in 40:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(shot)
	get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("labels"):
		town.labels.visible = not town.labels.visible
	elif event.is_action_pressed("debug"):
		debug = not debug


func _process(_delta: float) -> void:
	var hint := "WASD walk · Shift run · Space jump · F fly · L names · Tab debug · Esc mouse"
	if not debug:
		hud.text = ""
		return
	var p := player.global_position
	hud.text = "%s\n%d fps · x %.0f  z %.0f  y %.1f · %s" % [
		hint, Engine.get_frames_per_second(), p.x, p.z, p.y,
		"flying" if player.flying else "walking"]
