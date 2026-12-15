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

const SCALE_SMOOTHING := 4.0
const MIN_CHARACTER_SCALE := 0.5
const MAX_CHARACTER_SCALE := 2.0

const HIP_VERTICAL_OFFSET := 0.25

var _initial_holder_scale: Vector3
var _smoothed_scale := 1.0

const SCALE_MULTIPLIER := 2.0

const BODY_REFERENCE := {
	"shoulder_width": 0.24,
	"hip_width": 0.17,
	"torso_length": 0.30,
	"head_to_hip": 0.48
}


func setup(
	new_camera: Camera3D,
	new_character_holder: Node3D,
	new_video_display: TextureRect
) -> void:
	camera = new_camera
	character_holder = new_character_holder
	video_display = new_video_display
	
	_initial_holder_transform = character_holder.transform
	_initial_holder_scale = character_holder.scale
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
	
	target_hip_world += camera.global_transform.basis.y * HIP_VERTICAL_OFFSET

	var movement := target_hip_world - current_hip_world.origin

	if not _initialized:
		_initialized = true
		character_holder.global_position += movement
		return

	var weight := 1.0 - exp(-POSITION_SMOOTHING * delta)
	
	character_holder.global_position += movement * weight
	
	var measurements := _get_body_measurements(landmarks)

	if not measurements.is_empty():
		var target_scale := _estimate_body_scale(measurements)
		_update_scale(target_scale, delta)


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


func _update_scale(target_scale: float, delta: float) -> void:
	var weight := 1.0 - exp(-SCALE_SMOOTHING * delta)

	_smoothed_scale = lerpf(
		_smoothed_scale,
		target_scale,
		weight
	)

	character_holder.scale = (
		_initial_holder_scale * _smoothed_scale
	)


func _get_body_measurements(landmarks: Array) -> Dictionary:
	if landmarks.size() <= 24:
		return {}

	var shoulder_center := (
		Vector2(landmarks[11]["x"], landmarks[11]["y"]) +
		Vector2(landmarks[12]["x"], landmarks[12]["y"])
	) * 0.5

	var hip_center := (
		Vector2(landmarks[23]["x"], landmarks[23]["y"]) +
		Vector2(landmarks[24]["x"], landmarks[24]["y"])
	) * 0.5

	var shoulder_width := Vector2(
		landmarks[11]["x"] - landmarks[12]["x"],
		(landmarks[11]["y"] - landmarks[12]["y"])
	).length()

	var hip_width := Vector2(
		landmarks[23]["x"] - landmarks[24]["x"],
		landmarks[23]["y"] - landmarks[24]["y"]
	).length()

	var torso_length := shoulder_center.distance_to(hip_center)

	var head_to_hip := Vector2(
		landmarks[0]["x"],
		landmarks[0]["y"]
	).distance_to(hip_center)

	return {
		"shoulder_width": shoulder_width,
		"hip_width": hip_width,
		"torso_length": torso_length,
		"head_to_hip": head_to_hip
	}
	

func _estimate_body_scale(measurements: Dictionary) -> float:
	var estimates: Array[float] = []

	for key in BODY_REFERENCE:
		if measurements[key] <= 0.0:
			continue

		estimates.append(
			measurements[key] / BODY_REFERENCE[key]
		)

	if estimates.is_empty():
		return _smoothed_scale

	estimates.sort()

	var median := estimates[estimates.size() / 2]

	return clampf(
		median * SCALE_MULTIPLIER,
		MIN_CHARACTER_SCALE,
		MAX_CHARACTER_SCALE
	)
