class_name OverlayPositioner
extends RefCounted

const POSITION_SMOOTHING := 12.0

var camera: Camera3D
var character_holder: Node3D
var video_display: TextureRect
var skeleton: Skeleton3D

var _hips_index := -1
var _initialized := false

var _initial_holder_transform: Transform3D
var _has_initial_transform := false


func setup(
	new_camera: Camera3D,
	new_character_holder: Node3D,
	new_video_display: TextureRect
) -> void:
	camera = new_camera
	character_holder = new_character_holder
	video_display = new_video_display
	
	_initial_holder_transform = character_holder.transform
	_has_initial_transform = true


func set_skeleton(new_skeleton: Skeleton3D) -> void:
	skeleton = new_skeleton
	_hips_index = -1

	if not is_instance_valid(skeleton):
		return

	_hips_index = skeleton.find_bone("Hips")
	reset()


func reset() -> void:
	_initialized = false
	
	if is_instance_valid(character_holder) and _has_initial_transform:
		character_holder.transform = _initial_holder_transform


func apply(landmarks: Array, delta: float) -> void:
	if not is_instance_valid(skeleton):
		return

	if _hips_index == -1:
		return

	if not is_instance_valid(camera) or not is_instance_valid(character_holder):
		return

	if landmarks.size() <= 24:
		return

	var hip_center : Variant = _get_hip_center(landmarks)
	
	if hip_center == null:
		return

	var screen_position := _image_to_screen(hip_center)

	var hips_pose := skeleton.get_bone_global_pose(_hips_index)
	var current_hip_world := skeleton.global_transform * hips_pose

	# Preserve the current distance from the camera.
	var camera_local_hip := camera.to_local(current_hip_world.origin)
	var depth := -camera_local_hip.z

	if depth <= 0.0:
		return

	var target_hip_world := camera.project_position(
		screen_position,
		depth
	)

	var movement := target_hip_world - current_hip_world.origin

	if not _initialized:
		_initialized = true
		character_holder.global_position += movement
		return

	var weight := 1.0 - exp(-POSITION_SMOOTHING * delta)
	
	character_holder.global_position += movement * weight


func _get_hip_center(landmarks: Array) -> Variant:
	var left_hip: Dictionary = landmarks[23]
	var right_hip: Dictionary = landmarks[24]

	if (
		float(left_hip.get("v", 0.0)) < TrackingConfig.HIP_MIN_VISIBILITY
		or float(right_hip.get("v", 0.0)) < TrackingConfig.HIP_MIN_VISIBILITY
	):
		left_hip = landmarks[11]
		right_hip = landmarks[12]

	if (
		float(left_hip.get("v", 0.0)) < TrackingConfig.HIP_MIN_VISIBILITY
		or float(right_hip.get("v", 0.0)) < TrackingConfig.HIP_MIN_VISIBILITY
	):
		return null

	return Vector2(
		1.0 - (float(left_hip["x"]) + float(right_hip["x"])) * 0.5,
		(float(left_hip["y"]) + float(right_hip["y"])) * 0.5
	)


func _image_to_screen(image_position: Vector2) -> Vector2:
	var source_size := Vector2(
		video_display.texture.get_width(),
		video_display.texture.get_height()
	)

	var rect_size := video_display.size

	# Keep Aspect Covered scaling.
	var scale_factor : float = max(
		rect_size.x / source_size.x,
		rect_size.y / source_size.y
	)

	var displayed_size := source_size * scale_factor

	# Amount cropped from each side.
	var crop_offset := (displayed_size - rect_size) * 0.5

	var local_position := Vector2(
		image_position.x * displayed_size.x,
		image_position.y * displayed_size.y
	) - crop_offset

	# Convert to the camera's viewport coordinates.
	var viewport_size := camera.get_viewport().get_visible_rect().size

	return Vector2(
		local_position.x / rect_size.x * viewport_size.x,
		local_position.y / rect_size.y * viewport_size.y
	)
