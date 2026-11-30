extends Node

## Registers input actions at runtime. Actions already in the InputMap are left alone.

const KEYS := {
	"fwd": [KEY_W, KEY_UP], "back": [KEY_S, KEY_DOWN],
	"left": [KEY_A, KEY_LEFT], "right": [KEY_D, KEY_RIGHT],
	"run": [KEY_SHIFT], "jump": [KEY_SPACE],
	"fly": [KEY_F], "labels": [KEY_L], "debug": [KEY_TAB],
	"release_mouse": [KEY_ESCAPE],
}


func _enter_tree() -> void:
	for action in KEYS:
		for key in KEYS[action]:
			var event := InputEventKey.new()
			event.physical_keycode = key
			if not InputMap.has_action(action):
				InputMap.add_action(action, 0.2)
			InputMap.action_add_event(action, event)
