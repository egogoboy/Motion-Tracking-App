class_name BackgroundManager
extends RefCounted
## Switches the 3D viewport background (gray color / camera / 3D scene).

const INDEX_GRAY := 0
const INDEX_CAMERA := 1

var _holder: Node3D = null
var _viewport: SubViewport = null
var _world_env: WorldEnvironment = null
var _scenes: Array[PackedScene] = []
var _retargeter: PoseRetargeter = null


func setup(holder: Node3D, viewport: SubViewport, world_env: WorldEnvironment, scenes: Array[PackedScene], retargeter: PoseRetargeter) -> void:
	_holder = holder
	_viewport = viewport
	_world_env = world_env
	_scenes = scenes
	_retargeter = retargeter


func apply(index: int) -> void:
	for child in _holder.get_children():
		child.queue_free()

	_viewport.transparent_bg = false

	if index == INDEX_GRAY:
		if _world_env and _world_env.environment:
			_world_env.environment.background_mode = Environment.BG_COLOR
			_world_env.environment.background_color = Color(0.3, 0.3, 0.3)
		
		_retargeter.overlay_mode = false

	elif index == INDEX_CAMERA:
		_viewport.transparent_bg = true
		_holder.visible = false
		_retargeter.overlay_mode = true

	else:
		if index < 0 or index >= _scenes.size() or not _scenes[index]:
			push_warning("Для кнопки фона №%d не назначена 3D-сцена!" % index)
			return

		if _world_env and _world_env.environment:
			_world_env.environment.background_mode = Environment.BG_SKY

			if _world_env.environment.sky == null:
				var sky := Sky.new()
				sky.sky_material = ProceduralSkyMaterial.new()
				_world_env.environment.sky = sky

		var new_background := _scenes[index].instantiate() as Node3D
		_holder.add_child(new_background)
		_holder.visible = true
		_retargeter.overlay_mode = false
