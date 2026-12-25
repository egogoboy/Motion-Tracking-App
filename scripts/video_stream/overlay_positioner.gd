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

const SCALE_MULTIPLIER := 2.8

const BODY_REFERENCE := {
	"shoulder_width": 0.24,
	"hip_width": 0.17,
	"torso_length": 0.30,
	"head_to_hip": 0.48
}

const SCALE_CHANGE_THRESHOLD := 0.04
const SCALE_DETECTION_SMOOTHING := 3.0

var _previous_measurements: Dictionary = {}
var _reference_measurements: Dictionary = {}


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
	
	_previous_measurements.clear()
	_reference_measurements.clear()
	_smoothed_scale = 1.0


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

	var character_measurements := _get_character_measurements()

	if not measurements.is_empty() and not character_measurements.is_empty():
		var target_scale := _estimate_body_scale(
			measurements,
			character_measurements
		)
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

func _get_character_measurements() -> Dictionary:
	var left_shoulder_idx := skeleton.find_bone("LeftUpperArm")
	var right_shoulder_idx := skeleton.find_bone("RightUpperArm")

	var left_hip_idx := skeleton.find_bone("LeftUpperLeg")
	var right_hip_idx := skeleton.find_bone("RightUpperLeg")

	var hips_idx := skeleton.find_bone("Hips")
	var chest_idx := skeleton.find_bone("UpperChest")
	
	var head_idx := skeleton.find_bone("Head")

	if (
		left_shoulder_idx == -1 or
		right_shoulder_idx == -1 or
		left_hip_idx == -1 or
		right_hip_idx == -1 or
		hips_idx == -1 or
		chest_idx == -1
	):
		return {}

	var left_shoulder := skeleton.get_bone_global_rest(left_shoulder_idx).origin
	var right_shoulder := skeleton.get_bone_global_rest(right_shoulder_idx).origin

	var left_hip := skeleton.get_bone_global_rest(left_hip_idx).origin
	var right_hip := skeleton.get_bone_global_rest(right_hip_idx).origin

	var hips := skeleton.get_bone_global_rest(hips_idx).origin
	var chest := skeleton.get_bone_global_rest(chest_idx).origin
	
	var head := skeleton.get_bone_global_rest(head_idx).origin

	return {
		"shoulder_width": left_shoulder.distance_to(right_shoulder),
		"hip_width": left_hip.distance_to(right_hip),
		"torso_length": hips.distance_to(chest),
		"head_to_hip": hips.distance_to(head)
	}


func _get_body_measurements(landmarks: Array) -> Dictionary:
	if landmarks.size() <= 24:
		return {}

	var left_shoulder := Vector2(
		float(landmarks[11]["x"]),
		float(landmarks[11]["y"])
	)

	var right_shoulder := Vector2(
		float(landmarks[12]["x"]),
		float(landmarks[12]["y"])
	)

	var left_hip := Vector2(
		float(landmarks[23]["x"]),
		float(landmarks[23]["y"])
	)

	var right_hip := Vector2(
		float(landmarks[24]["x"]),
		float(landmarks[24]["y"])
	)

	var nose := Vector2(
		float(landmarks[0]["x"]),
		float(landmarks[0]["y"])
	)

	var shoulder_center := (left_shoulder + right_shoulder) * 0.5
	var hip_center := (left_hip + right_hip) * 0.5

	return {
		"shoulder_width": left_shoulder.distance_to(right_shoulder),
		"hip_width": left_hip.distance_to(right_hip),
		"torso_length": shoulder_center.distance_to(hip_center),
		"head_to_hip": nose.distance_to(hip_center)
	}
	
	
func _estimate_body_scale(
	measurements: Dictionary,
	character_measurements: Dictionary
) -> float:

	if _reference_measurements.is_empty():
		_reference_measurements = measurements.duplicate()
		_previous_measurements = measurements.duplicate()
		return _smoothed_scale

	var ratios := {}

	for key in measurements:
		var current: float = measurements[key]
		var reference: float = _reference_measurements[key]

		if current <= 0.0 or reference <= 0.0:
			continue

		ratios[key] = current / reference

	_previous_measurements = measurements.duplicate()

	if ratios.size() < 4:
		return _smoothed_scale

	var shoulder = ratios["shoulder_width"]
	var hip = ratios["hip_width"]
	var torso = ratios["torso_length"]
	var head_hip = ratios["head_to_hip"]

	var weights := {
		"shoulder_width": 1.0,
		"hip_width": 1.0,
		"torso_length": 1.0,
		"head_to_hip": 1.0
	}

	# Detect body rotation.
	var width_change = (shoulder + hip) * 0.5

	if width_change < 0.9 and torso > 0.9 and head_hip > 0.9:
		weights["shoulder_width"] = 0.2
		weights["hip_width"] = 0.2

	# Detect forward/backward bending.
	if torso < 0.9 and shoulder > 0.9 and hip > 0.9:
		weights["torso_length"] = 0.2

	var weighted_sum := 0.0
	var total_weight := 0.0

	for key in ratios:
		var weight: float = weights[key]

		weighted_sum += ratios[key] * weight
		total_weight += weight

	if total_weight <= 0.0:
		return _smoothed_scale

	var estimated_ratio := weighted_sum / total_weight

	var target_scale := estimated_ratio * SCALE_MULTIPLIER

	return clampf(
		target_scale,
		MIN_CHARACTER_SCALE,
		MAX_CHARACTER_SCALE
	)


func _get_world_point(landmark: Dictionary) -> Vector3:
	return Vector3(
		float(landmark["wx"]),
		float(landmark["wy"]),
		float(landmark["wz"])
	)
