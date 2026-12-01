extends Node

## Registers input actions at runtime. Actions already in the InputMap are left alone.

const KEYS := {
	"pan_up": [KEY_W, KEY_UP], "pan_down": [KEY_S, KEY_DOWN],
	"pan_left": [KEY_A, KEY_LEFT], "pan_right": [KEY_D, KEY_RIGHT],
	"turn_left": [KEY_Q], "turn_right": [KEY_E],
	"zoom_in": [KEY_Z, KEY_EQUAL], "zoom_out": [KEY_X, KEY_MINUS],
	"tilt_up": [KEY_R], "tilt_down": [KEY_F],
	"labels": [KEY_L], "debug": [KEY_TAB], "reset": [KEY_HOME],
}


func _enter_tree() -> void:
	for action in KEYS:
		for key in KEYS[action]:
			var event := InputEventKey.new()
			event.physical_keycode = key
			if not InputMap.has_action(action):
				InputMap.add_action(action, 0.2)
			InputMap.action_add_event(action, event)
