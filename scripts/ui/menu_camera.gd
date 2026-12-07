class_name MenuCamera
extends Node
## All camera + side-panel tweens of the main menu. Add it as a child of the
## menu (it needs to be in the tree to create tweens), then call setup().

const POS_NORMAL := Vector3(0.75, 1.7, 1.15)
const ROT_NORMAL := Vector3(-20.0, 45.0, 0.0)

const POS_CHOOSING := Vector3(2.3, 1.4, 2.4)
const ROT_CHOOSING := Vector3(-10.0, 45.0, 0.0)

const POS_TRACKING := Vector3(2.3, 1.4, 2.4)
const ROT_TRACKING := Vector3(-10.0, 45.0, 0.0)

const PANEL_WIDTH_NORMAL := 244.0
const PANEL_WIDTH_WIDE := 350.0

var _panel: PanelContainer = null
var _camera: Camera3D = null


func setup(panel: PanelContainer, camera: Camera3D) -> void:
	_panel = panel
	_camera = camera


func _new_tween() -> Tween:
	return create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## Menu -> character/background selection: widen panel, move camera, fade grid in.
func to_choosing(active_grid: Control) -> void:
	var tween := _new_tween()
	tween.tween_property(_panel, "custom_minimum_size:x", PANEL_WIDTH_WIDE, 0.4)
	tween.tween_property(_camera, "position", POS_CHOOSING, 0.45)
	tween.tween_property(_camera, "rotation_degrees", ROT_CHOOSING, 0.45)
	tween.tween_property(active_grid, "modulate:a", 1.0, 0.3).set_delay(0.15)


## Selection -> menu: fade grid out, restore panel and camera, then call on_finished.
func to_normal(active_grid: Control, on_finished: Callable) -> void:
	var tween := _new_tween()
	tween.tween_property(active_grid, "modulate:a", 0.0, 0.15)
	tween.tween_property(_panel, "custom_minimum_size:x", PANEL_WIDTH_NORMAL, 0.4)
	tween.tween_property(_camera, "position", POS_NORMAL, 0.45)
	tween.tween_property(_camera, "rotation_degrees", ROT_NORMAL, 0.45)

	tween.chain().tween_callback(on_finished)


## Start of tracking: fade the panel out (then hide it) and move the camera.
func to_tracking() -> void:
	var tween := _new_tween()
	tween.tween_property(_panel, "modulate:a", 0.0, 0.3)
	tween.tween_property(_camera, "position", POS_TRACKING, 0.6)
	tween.tween_property(_camera, "rotation_degrees", ROT_TRACKING, 0.6)
	tween.chain().tween_callback(_panel.hide)


## End of tracking: show the panel again and return the camera.
func from_tracking() -> void:
	_panel.show()

	var tween := _new_tween()
	tween.tween_property(_panel, "modulate:a", 1.0, 0.3)
	tween.tween_property(_camera, "position", POS_NORMAL, 0.5)
	tween.tween_property(_camera, "rotation_degrees", ROT_NORMAL, 0.5)
