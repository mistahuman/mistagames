extends Node3D

## Orbit camera around a point on the table, like holding a model and turning
## it. Left drag turns, right drag pans, wheel zooms. Depth of field follows the
## focus point, so close up the town reads as a miniature (tilt-shift).

@export var distance := 260.0
@export var min_distance := 25.0
@export var max_distance := 700.0
@export var yaw := 20.0
@export var pitch := 42.0          ## degrees above the horizon
@export var min_pitch := 12.0
@export var max_pitch := 85.0
@export var turn_speed := 90.0     ## degrees per second, keys
@export var pan_speed := 0.9       ## fraction of the distance per second, keys
@export var mouse_turn := 0.3      ## degrees per pixel
@export var zoom_step := 1.12
## How much the blur grows with the distance from the focus point. 0 disables it.
@export var tilt_shift := 1.0
@export var bounds := 260.0        ## the focus point stays this close to `centre`
@export var centre := Vector2.ZERO

var camera := Camera3D.new()
var attributes := CameraAttributesPractical.new()
var _dragging := 0                 # 0, MOUSE_BUTTON_LEFT or MOUSE_BUTTON_RIGHT
var _home := {}


func _ready() -> void:
	camera.fov = 35.0
	camera.near = 0.5
	camera.far = 4000.0
	camera.attributes = attributes
	add_child(camera)
	_home = {"p": position, "d": distance, "y": yaw, "t": pitch}
	_apply()


func reset() -> void:
	position = _home["p"]
	distance = _home["d"]
	yaw = _home["y"]
	pitch = _home["t"]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			distance /= zoom_step
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			distance *= zoom_step
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			var b := MOUSE_BUTTON_LEFT if mb.button_index == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_RIGHT
			_dragging = b if mb.pressed else 0
	elif event is InputEventMouseMotion and _dragging != 0:
		var rel := (event as InputEventMouseMotion).relative
		if _dragging == MOUSE_BUTTON_LEFT:
			yaw -= rel.x * mouse_turn
			pitch += rel.y * mouse_turn
		else:
			# Pan so the table follows the hand: one pixel is roughly one
			# pixel's worth of ground at the focus distance.
			var px := distance * tan(deg_to_rad(camera.fov / 2.0)) * 2.0 / get_viewport().get_visible_rect().size.y
			_pan(Vector2(-rel.x, -rel.y) * px)


func _process(delta: float) -> void:
	yaw += (Input.get_axis("turn_left", "turn_right")) * turn_speed * delta
	pitch += (Input.get_axis("tilt_down", "tilt_up")) * turn_speed * 0.5 * delta
	if Input.is_action_pressed("zoom_in"):
		distance /= pow(zoom_step, delta * 8.0)
	if Input.is_action_pressed("zoom_out"):
		distance *= pow(zoom_step, delta * 8.0)
	var keys := Vector2(Input.get_axis("pan_left", "pan_right"), Input.get_axis("pan_up", "pan_down"))
	if keys != Vector2.ZERO:
		_pan(keys * distance * pan_speed * delta)
	_apply()


## Screen-space pan: x along the camera's right, y along its forward on the table.
func _pan(d: Vector2) -> void:
	var r := deg_to_rad(yaw)
	var right := Vector3(cos(r), 0.0, -sin(r))
	var fwd := Vector3(-sin(r), 0.0, -cos(r))
	position += right * d.x - fwd * d.y
	var flat := Vector2(position.x, position.z) - centre
	if flat.length() > bounds:
		flat = centre + flat.normalized() * bounds
		position = Vector3(flat.x, position.y, flat.y)


func _apply() -> void:
	distance = clampf(distance, min_distance, max_distance)
	pitch = clampf(pitch, min_pitch, max_pitch)
	rotation_degrees = Vector3(-pitch, yaw, 0.0)
	camera.position = Vector3(0.0, 0.0, distance)
	# Sharp in a band around the focus point, soft in front and behind it. The
	# band narrows when close, which is what makes a real town look small.
	attributes.dof_blur_far_enabled = tilt_shift > 0.0
	attributes.dof_blur_near_enabled = tilt_shift > 0.0
	attributes.dof_blur_far_distance = distance * 1.15
	attributes.dof_blur_far_transition = distance * 0.6
	attributes.dof_blur_near_distance = distance * 0.8
	attributes.dof_blur_near_transition = distance * 0.4
	attributes.dof_blur_amount = 0.08 * tilt_shift
