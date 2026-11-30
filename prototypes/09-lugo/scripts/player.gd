extends CharacterBody3D

## First person walker. F toggles a fly mode that ignores collisions, for
## getting out of courtyards and for looking at the town from above.

@export var walk_speed := 4.0
@export var run_speed := 8.0
@export var fly_speed := 25.0
@export var jump_velocity := 4.5
@export var gravity := 12.0
@export var mouse_sensitivity := 0.0025
@export var eye_height := 1.65

var flying := false
var camera := Camera3D.new()


func _ready() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.35
	shape.height = 1.8
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position.y = 0.9
	add_child(col)
	camera.position.y = eye_height
	camera.fov = 70.0
	camera.far = 3000.0
	add_child(camera)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("release_mouse"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("fly"):
		flying = not flying
		velocity = Vector3.ZERO
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		camera.rotate_x(-event.relative.y * mouse_sensitivity)
		camera.rotation.x = clampf(camera.rotation.x, -1.5, 1.5)


func _physics_process(delta: float) -> void:
	var input := Input.get_vector("left", "right", "fwd", "back")
	if flying:
		var dir := camera.global_basis * Vector3(input.x, 0.0, input.y)
		if Input.is_action_pressed("jump"):
			dir.y += 1.0
		var speed := fly_speed * (3.0 if Input.is_action_pressed("run") else 1.0)
		global_position += dir.normalized() * speed * delta
		return
	var dir := global_basis * Vector3(input.x, 0.0, input.y)
	var speed := run_speed if Input.is_action_pressed("run") else walk_speed
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		if Input.is_action_just_pressed("jump"):
			velocity.y = jump_velocity
	else:
		velocity.y -= gravity * delta
	move_and_slide()
	if global_position.y < -20.0:
		global_position.y = 2.0
		velocity = Vector3.ZERO
