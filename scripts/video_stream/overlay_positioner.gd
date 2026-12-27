class_name OverlayPositioner
extends RefCounted

# --------------------------------------------------
# POSITION
# --------------------------------------------------

const POSITION_SMOOTHING := 12.0
const HIP_VERTICAL_OFFSET := 0.25

# --------------------------------------------------
# SCALE
# --------------------------------------------------

const SCALE_SMOOTHING := 4.0

const MIN_CHARACTER_SCALE := 0.2
const MAX_CHARACTER_SCALE := 6.0

const SCALE_DETECTION_SMOOTHING := 3.0

const BASE_SCALE_MULTIPLIER = 1.3

# Threshold for detecting body rotation.
const ROTATION_THRESHOLD := 0.20

# Minimum reliable landmark visibility.
const MIN_LANDMARK_VISIBILITY := 0.4

const Y_CORRECTION := [0.25, 0.0, 0.15, 0.0, 0.0, -0.1]
const SCALE_MULTIPLIER := [0.98, 1.0, 1.0, 0.99, 1.0, 0.99]

# --------------------------------------------------
# REFERENCES
# --------------------------------------------------

var camera: Camera3D
var character_holder: Node3D
var video_display: TextureRect
var skeleton: Skeleton3D

var _last_log_ms := 0

var character_id := 0

# --------------------------------------------------
# STATE
# --------------------------------------------------

var _hips_index := -1
var _initialized := false

var _initial_holder_transform: Transform3D
var _has_initial_transform := false

var _initial_holder_scale: Vector3
var _smoothed_scale := 1.0

var _reference_measurements: Dictionary = {}
var _smoothed_measurements: Dictionary = {}


# ==================================================
# SETUP
# ==================================================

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
	
	print(character_id)
	
	reset()


func reset() -> void:

	_initialized = false

	if is_instance_valid(character_holder) and _has_initial_transform:
		character_holder.transform = _initial_holder_transform

	_reference_measurements.clear()
	_smoothed_measurements.clear()

	_smoothed_scale = 1.0


# ==================================================
# MAIN UPDATE
# ==================================================

func apply(landmarks: Array, delta: float) -> void:

	if not is_instance_valid(skeleton):
		return

	if _hips_index == -1:
		return

	if not is_instance_valid(camera):
		return

	if not is_instance_valid(character_holder):
		return

	if landmarks.size() <= 24:
		return
		
	_update_body_scale(landmarks, delta)

	# --------------------------------------------------
	# HIP POSITION
	# --------------------------------------------------

	var hip_center: Variant = _get_hip_center(landmarks)

	if hip_center == null:
		return

	var screen_position := _image_to_screen(hip_center)

	var hips_pose := skeleton.get_bone_global_pose(_hips_index)
	var current_hip_world := skeleton.global_transform * hips_pose

	var camera_local_hip := camera.to_local(current_hip_world.origin)
	var depth := -camera_local_hip.z

	if depth <= 0.0:
		return

	var target_hip_world := camera.project_position(
		screen_position,
		depth
	)
	
	var y_offset := 0.0
	if character_id >= 0 and character_id < Y_CORRECTION.size():
		y_offset = Y_CORRECTION[character_id]

	target_hip_world += camera.global_transform.basis.y * y_offset

	var movement := target_hip_world - current_hip_world.origin

	if not _initialized:

		_initialized = true
		character_holder.global_position += movement

	else:

		var position_weight := 1.0 - exp(
			-POSITION_SMOOTHING * delta
		)

		character_holder.global_position += movement * position_weight


# ==================================================
# HIP CENTER
# ==================================================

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
		1.0 - (
			float(left_hip["x"]) +
			float(right_hip["x"])
		) * 0.5,

		(
			float(left_hip["y"]) +
			float(right_hip["y"])
		) * 0.5
	)


# ==================================================
# IMAGE TO SCREEN
# ==================================================

func _image_to_screen(image_position: Vector2) -> Vector2:

	if not is_instance_valid(video_display):
		return Vector2.ZERO

	if video_display.texture == null:
		return Vector2.ZERO

	var source_size := Vector2(
		video_display.texture.get_width(),
		video_display.texture.get_height()
	)

	var rect_size := video_display.size

	if source_size.x <= 0.0 or source_size.y <= 0.0:
		return Vector2.ZERO

	if rect_size.x <= 0.0 or rect_size.y <= 0.0:
		return Vector2.ZERO

	var scale_factor : float = max(
		rect_size.x / source_size.x,
		rect_size.y / source_size.y
	)

	var displayed_size := source_size * scale_factor

	var crop_offset := (
		displayed_size - rect_size
	) * 0.5

	var local_position := Vector2(
		image_position.x * displayed_size.x,
		image_position.y * displayed_size.y
	) - crop_offset

	var viewport_size := camera.get_viewport().get_visible_rect().size

	return Vector2(
		local_position.x / rect_size.x * viewport_size.x,
		local_position.y / rect_size.y * viewport_size.y
	)


# ==================================================
# SCALE UPDATE
# ==================================================

func _update_scale(target_scale: float, delta: float) -> void:

	var weight := 1.0 - exp(
		-SCALE_SMOOTHING * delta
	)

	_smoothed_scale = lerpf(
		_smoothed_scale,
		target_scale,
		weight
	)

	character_holder.scale = (
		_initial_holder_scale * _smoothed_scale * SCALE_MULTIPLIER[character_id]
	)


# ==================================================
# BODY MEASUREMENTS
# ==================================================

func _get_body_measurements(landmarks: Array) -> Dictionary:

	if landmarks.size() <= 24:
		return {}

	var required_indices := [0, 11, 12, 23, 24]

	for index in required_indices:

		if float(landmarks[index].get("v", 0.0)) < MIN_LANDMARK_VISIBILITY:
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

	var shoulder_center := (
		left_shoulder + right_shoulder
	) * 0.5

	var hip_center := (
		left_hip + right_hip
	) * 0.5

	return {
		"shoulder_width": left_shoulder.distance_to(right_shoulder),
		"hip_width": left_hip.distance_to(right_hip),
		"torso_length": shoulder_center.distance_to(hip_center),
		"head_to_hip": nose.distance_to(hip_center)
	}


# ==================================================
# SCALE ESTIMATION
# ==================================================

func _estimate_body_scale(measurements: Dictionary) -> float:

	# --------------------------------------------------
	# INITIAL REFERENCE
	# --------------------------------------------------

	if _reference_measurements.is_empty():

		_reference_measurements = measurements.duplicate()
		_smoothed_measurements = measurements.duplicate()

		return _smoothed_scale

	# --------------------------------------------------
	# CALCULATE RATIOS
	# --------------------------------------------------

	var ratios := {}

	for key in measurements:

		var current: float = measurements[key]
		var reference: float = _reference_measurements[key]

		if current <= 0.0 or reference <= 0.0:
			continue

		ratios[key] = current / reference

	if ratios.size() < 4:
		return _smoothed_scale

	# --------------------------------------------------
	# SMOOTH MEASUREMENTS
	# --------------------------------------------------

	for key in ratios:

		if not _smoothed_measurements.has(key):
			_smoothed_measurements[key] = measurements[key]

		_smoothed_measurements[key] = lerpf(
			_smoothed_measurements[key],
			measurements[key],
			0.15
		)

		ratios[key] = (
			_smoothed_measurements[key] /
			_reference_measurements[key]
		)

	# --------------------------------------------------
	# EXTRACT RATIOS
	# --------------------------------------------------

	var shoulder: float = ratios["shoulder_width"]
	var hip: float = ratios["hip_width"]

	var torso: float = ratios["torso_length"]
	var head_hip: float = ratios["head_to_hip"]

	# --------------------------------------------------
	# VERTICAL SCALE
	# --------------------------------------------------

	var vertical_scale := (
		torso + head_hip
	) * 0.5

	# --------------------------------------------------
	# ROTATION DETECTION
	# --------------------------------------------------

	var width_scale := (
		shoulder + hip
	) * 0.5

	var is_rotated := (
		width_scale < vertical_scale * (1.0 - ROTATION_THRESHOLD)
		or
		width_scale > vertical_scale * (1.0 + ROTATION_THRESHOLD)
	)

	# --------------------------------------------------
	# FINAL SCALE
	# --------------------------------------------------

	var estimated_ratio: float

	if is_rotated:

		# Ignore width during body rotation.
		estimated_ratio = vertical_scale

	else:

		# Use all measurements.
		estimated_ratio = (
			shoulder +
			hip +
			torso +
			head_hip
		) * 0.25

	# --------------------------------------------------
	# LIMIT EXTREME VALUES
	# --------------------------------------------------

	return clampf(
		estimated_ratio,
		MIN_CHARACTER_SCALE,
		MAX_CHARACTER_SCALE
	)


func _update_body_scale(landmarks: Array, delta: float) -> void:
	var log_now := Time.get_ticks_msec() - _last_log_ms >= 500
	
	if log_now:
		_last_log_ms = Time.get_ticks_msec()
		print("visibility 11,12,23,24: ", [11, 12, 23, 24].map(
			func(i): return landmarks[i].get("v", 0.0)))
			
	for i in [11, 12, 23, 24]:
		if float(landmarks[i].get("v", 0.0)) < MIN_LANDMARK_VISIBILITY:
			return  # keep the last scale

	var person_shoulders := (_landmark_to_screen(landmarks[11]) + _landmark_to_screen(landmarks[12])) * 0.5
	var person_hips := (_landmark_to_screen(landmarks[23]) + _landmark_to_screen(landmarks[24])) * 0.5
	var person_torso := person_shoulders.distance_to(person_hips)

	var names := SkeletonMap.BONE_NAMES
	var model_shoulders := (_bone_to_screen(names["left_arm"]) + _bone_to_screen(names["right_arm"])) * 0.5
	var model_hips := (_bone_to_screen(names["left_thigh"]) + _bone_to_screen(names["right_thigh"])) * 0.5
	var model_torso := model_shoulders.distance_to(model_hips)

	if person_torso < 1.0 or model_torso < 1.0:
		return

	var current := character_holder.scale.x / _initial_holder_scale.x
	var target := clampf(current * person_torso / model_torso,
			MIN_CHARACTER_SCALE, MAX_CHARACTER_SCALE)
	var weight := 1.0 - exp(-SCALE_SMOOTHING * delta)

	character_holder.scale = _initial_holder_scale * lerpf(current, target, weight) * SCALE_MULTIPLIER[character_id]
	
	if log_now:
		print("person: %.0f | model: %.0f | scale: %.2f" % [person_torso, model_torso, current])


func _landmark_to_screen(landmark: Dictionary) -> Vector2:
	# Mirror x, because the video is flipped
	return _image_to_screen(Vector2(1.0 - float(landmark["x"]), float(landmark["y"])))


func _bone_to_screen(bone_name: String) -> Vector2:
	var index := skeleton.find_bone(bone_name)  # these bones must exist
	var bone_world := skeleton.global_transform * skeleton.get_bone_global_pose(index)
	return camera.unproject_position(bone_world.origin)
