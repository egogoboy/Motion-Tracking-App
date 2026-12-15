class_name PoseRetargeter
extends RefCounted
## Applies one MediaPipe frame to a Skeleton3D.
## Owns the bone map and all smoothing state. Port of the Blender script.

var skeleton: Skeleton3D = null
var bone_indices: Dictionary = {}
var child_bone_indices: Dictionary = {}

var _smoothed_directions: Dictionary = {}
var _smoothed_hip_position: Variant = null
var _base_hip_width: Variant = null
var _smoothed_hip_rotation: Variant = null
var _smoothed_chest_rotation: Variant = null
var _smoothed_head_rotation: Variant = null

var _pose_validator := PoseValidator.new()

var _invalid_frame_count := 0
var _tracking_lost := false

var overlay_mode := false

const INVALID_FRAMES_BEFORE_RESET := 8

# -------------------------------------------------------------------
# SETUP / RESET
# -------------------------------------------------------------------

## Called whenever the character changes (null = no skeleton).
func setup(new_skeleton: Skeleton3D) -> void:
	skeleton = new_skeleton
	reset_state()
	_prepare_bone_map()

	if skeleton != null:
		print_skeleton_info()


func reset_state() -> void:
	reset_retargeting_state()
	_pose_validator.reset()


func reset_retargeting_state() -> void:
	_smoothed_directions.clear()
	_smoothed_hip_position = null
	_smoothed_hip_rotation = null
	_smoothed_chest_rotation = null
	_smoothed_head_rotation = null
	_base_hip_width = null


func reset_pose() -> void:
	if not is_instance_valid(skeleton):
		return

	skeleton.reset_bone_poses()


func _prepare_bone_map() -> void:
	bone_indices.clear()
	child_bone_indices.clear()

	if skeleton == null:
		return

	for logical_name in SkeletonMap.BONE_NAMES:
		var bone_name: String = SkeletonMap.BONE_NAMES[logical_name]
		var bone_index := skeleton.find_bone(bone_name)

		if bone_index == -1:
			push_warning("Bone not found: " + bone_name)
			continue

		bone_indices[logical_name] = bone_index

		# Not every bone has a child entry (hips is handled separately).
		if not SkeletonMap.BONE_CHILDREN.has(logical_name):
			continue

		var child_name: String = SkeletonMap.BONE_CHILDREN[logical_name]
		var child_index := skeleton.find_bone(child_name)

		if child_index == -1:
			push_warning("Child bone not found for %s: %s" % [logical_name, child_name])
		else:
			child_bone_indices[logical_name] = child_index


func print_skeleton_info() -> void:
	print("Skeleton found: ", skeleton.name)
	print("Bone count: ", skeleton.get_bone_count())
	print("Mapped bones: ", bone_indices.size())
	print("Mapped bone directions: ", child_bone_indices.size())

	for logical_name in SkeletonMap.BONE_NAMES:
		var bone_index: int = bone_indices.get(logical_name, -1)
		var child_index: int = child_bone_indices.get(logical_name, -1)

		print(
			logical_name,
			" -> bone: ", bone_index,
			", child: ", child_index
		)


# -------------------------------------------------------------------
# APPLY ONE MEDIAPIPE FRAME
# -------------------------------------------------------------------

func apply(landmarks: Array, delta: float) -> bool:
	if not is_instance_valid(skeleton):
		return false
	
	if not _pose_validator.validate(landmarks, delta):
		if _pose_validator.state == PoseValidator.State.RECOVERING:
			reset_pose()
			reset_retargeting_state()
			# reset_state() also resets the validator,
			# so preserve its recovery state separately.
			_pose_validator.state = PoseValidator.State.RECOVERING
		return false

	var p := LandmarkParser.get_landmarks(landmarks)
	
	if p.is_empty():
		return false
	
	if not _is_frame_valid(p):
		_invalid_frame_count += 1

		if _invalid_frame_count >= INVALID_FRAMES_BEFORE_RESET:
			if not _tracking_lost:
				reset_pose()
				reset_state()
				_tracking_lost = true

		return false

	_invalid_frame_count = 0

	_tracking_lost = false

	_update_hips_transform(landmarks, p)

	var targets := LandmarkParser.build_targets(p)

	for logical_name in SkeletonMap.UPDATE_ORDER:
		var direction: Variant = targets.get(logical_name)

		if direction == null:
			continue

		var smoothed_direction: Vector3 = _smooth_direction(logical_name, direction)

		_set_bone_direction(logical_name, smoothed_direction)

		# Direction gives only 2 degrees of freedom (no twist around the bone).
		# Chest and head get a full orientation that overrides it.
		if logical_name == "spine2":
			_update_chest_rotation(p)

		if logical_name == "head":
			_update_head_rotation(p)
	
	return true


# -------------------------------------------------------------------
# SMOOTHING
# -------------------------------------------------------------------

func _smooth_direction(key: String, direction: Vector3) -> Vector3:
	if not _smoothed_directions.has(key):
		_smoothed_directions[key] = direction
		return direction

	var previous: Vector3 = _smoothed_directions[key]
	var smoothed := previous.lerp(direction, TrackingConfig.SMOOTHING)

	if smoothed.length() < 0.000001:
		smoothed = direction
	else:
		smoothed = smoothed.normalized()

	_smoothed_directions[key] = smoothed
	return smoothed


func _smooth_rotation(previous: Variant, desired: Quaternion) -> Quaternion:
	if previous == null:
		return desired

	var previous_rotation: Quaternion = previous
	return previous_rotation.slerp(desired, TrackingConfig.SMOOTHING)


# -------------------------------------------------------------------
# BONE RETARGETING (PORT OF BLENDER set_bone_direction)
# -------------------------------------------------------------------

## Where the bone's head ends up if its parent moved from rest to its current pose.
func _position_under_parent(bone_index: int, rest: Transform3D) -> Vector3:
	var parent_index := skeleton.get_bone_parent(bone_index)

	if parent_index == -1:
		return rest.origin

	var parent_rest: Transform3D = skeleton.get_bone_global_rest(parent_index)
	var parent_pose: Transform3D = skeleton.get_bone_global_pose(parent_index)
	return parent_pose * parent_rest.affine_inverse() * rest.origin


func _set_bone_direction(logical_name: String, target_direction: Vector3) -> void:
	if skeleton == null:
		return

	if not bone_indices.has(logical_name) or not child_bone_indices.has(logical_name):
		return

	var bone_index: int = bone_indices[logical_name]
	var child_index: int = child_bone_indices[logical_name]

	var rest: Transform3D = skeleton.get_bone_global_rest(bone_index)
	var child_rest: Transform3D = skeleton.get_bone_global_rest(child_index)

	var rest_vector := child_rest.origin - rest.origin
	if rest_vector.length() < 0.00001 or target_direction.length() < 0.00001:
		return

	var rest_direction := rest_vector.normalized()
	target_direction = target_direction.normalized()

	# Get the parent's rotation relative to its rest pose.
	var parent_index := skeleton.get_bone_parent(bone_index)

	var parent_delta := Basis.IDENTITY

	if parent_index != -1:
		var parent_rest := skeleton.get_bone_global_rest(parent_index)
		var parent_pose := skeleton.get_bone_global_pose(parent_index)
		
		parent_delta = (
			parent_pose.basis * parent_rest.basis.inverse()
		).orthonormalized()

	# Apply the parent's rotation to the original bone orientation.
	var inherited_basis := parent_delta * rest.basis

	# Calculate the bone direction after inheriting parent rotation.
	var inherited_direction := (
		parent_delta * rest_vector
	).normalized()

	# Correct the direction using MediaPipe landmarks.
	var delta := Quaternion(inherited_direction, target_direction)
	var desired_basis := Basis(delta) * inherited_basis
	var desired_head := _position_under_parent(bone_index, rest)

	skeleton.set_bone_global_pose(
		bone_index,
		Transform3D(desired_basis, desired_head)
	)


func _is_frame_valid(p: Dictionary) -> bool:
	# Critical landmarks
	var required := [
		"left_shoulder",
		"right_shoulder",
		"left_hip",
        "right_hip"
	]

	for key in required:
		if p.get(key) == null:
			return false

	# Count visible landmarks
	var visible_count := 0

	for value in p.values():
		if value != null:
			visible_count += 1

	return visible_count >= 8


# -------------------------------------------------------------------
# HIPS / CHEST / HEAD (PORT OF BLENDER FUNCTIONS)
# -------------------------------------------------------------------

func _update_hips_transform(landmarks: Array, p: Dictionary) -> void:
	var hips_index: int = bone_indices.get("hips", -1)
	if hips_index == -1:
		return

	var hips_rest: Transform3D = skeleton.get_bone_global_rest(hips_index)
	var target_position := Vector3.ZERO

	# Blender used image_landmarks. In the current tracker payload, normalized
	# image x/y are included in the same "landmarks" array.
	if landmarks.size() > 24:
		var p1: Dictionary = landmarks[23]
		var p2: Dictionary = landmarks[24]

		if float(p1.get("v", 0.0)) < TrackingConfig.HIP_MIN_VISIBILITY or float(p2.get("v", 0.0)) < TrackingConfig.HIP_MIN_VISIBILITY:
			p1 = landmarks[11]
			p2 = landmarks[12]

		if float(p1.get("v", 0.0)) >= TrackingConfig.HIP_MIN_VISIBILITY and float(p2.get("v", 0.0)) >= TrackingConfig.HIP_MIN_VISIBILITY:
			var cx := (float(p1["x"]) + float(p2["x"])) * 0.5 - 0.5
			var cy := (float(p1["y"]) + float(p2["y"])) * 0.5 - 0.5

			var hip_width := Vector2(
				float(p1["x"]) - float(p2["x"]),
				float(p1["y"]) - float(p2["y"])
			).length()

			if _base_hip_width == null and hip_width > TrackingConfig.HIP_MIN_WIDTH:
				_base_hip_width = hip_width

			# Hip width relative to the first measurement is a proxy for depth.
			var depth_offset := 0.0
			if _base_hip_width != null and hip_width > TrackingConfig.HIP_MIN_WIDTH:
				depth_offset = (hip_width - float(_base_hip_width)) / float(_base_hip_width)

			target_position = Vector3(
				cx * TrackingConfig.AXIS_SIGNS.x * TrackingConfig.MOVE_SCALE_X,
				-cy * TrackingConfig.MOVE_SCALE_Y,
				0.0
			)

	if _smoothed_hip_position == null:
		_smoothed_hip_position = target_position
	else:
		var previous_position: Vector3 = _smoothed_hip_position
		_smoothed_hip_position = previous_position.lerp(target_position, TrackingConfig.SMOOTHING)

	var lh: Variant = p.get("left_hip")
	var rh: Variant = p.get("right_hip")
	var ls: Variant = p.get("left_shoulder")
	var rs: Variant = p.get("right_shoulder")

	var desired_rotation := hips_rest.basis.get_rotation_quaternion()

	if lh != null and rh != null and ls != null and rs != null:
		var hip_right: Vector3 = (rh - lh).normalized()
		var up_vector: Vector3 = (LandmarkParser.midpoint(ls, rs) - LandmarkParser.midpoint(lh, rh)).normalized()

		var forward_vector := hip_right.cross(up_vector)
		if forward_vector.length() > 0.00001:
			forward_vector = forward_vector.normalized()
			var ortho_right := up_vector.cross(forward_vector).normalized()

			var target_basis := Basis(ortho_right, up_vector, forward_vector)
			desired_rotation = (target_basis * hips_rest.basis).get_rotation_quaternion()

	_smoothed_hip_rotation = _smooth_rotation(_smoothed_hip_rotation, desired_rotation)

	var final_hip_rotation: Quaternion = _smoothed_hip_rotation
	var final_hip_position: Vector3 = (
		Vector3.ZERO if overlay_mode else _smoothed_hip_position
	)

	var hips_transform := Transform3D(
		Basis(final_hip_rotation),
		hips_rest.origin + final_hip_position
	)

	skeleton.set_bone_global_pose(hips_index, hips_transform)


func _update_chest_rotation(p: Dictionary) -> void:
	var ls: Variant = p.get("left_shoulder")
	var rs: Variant = p.get("right_shoulder")
	var lh: Variant = p.get("left_hip")
	var rh: Variant = p.get("right_hip")

	if ls == null or rs == null or lh == null or rh == null:
		return

	var chest_index: int = bone_indices.get("spine2", -1)
	if chest_index == -1:
		return

	var rest: Transform3D = skeleton.get_bone_global_rest(chest_index)

	var shoulder_right: Vector3 = (rs - ls).normalized()
	var up_vector: Vector3 = (LandmarkParser.midpoint(ls, rs) - LandmarkParser.midpoint(lh, rh)).normalized()

	var forward_vector := shoulder_right.cross(up_vector)
	if forward_vector.length() < 0.00001:
		return

	forward_vector = forward_vector.normalized()
	var ortho_right := up_vector.cross(forward_vector).normalized()

	var target_basis := Basis(ortho_right, up_vector, forward_vector)
	var desired_rotation := (target_basis * rest.basis).get_rotation_quaternion()

	_smoothed_chest_rotation = _smooth_rotation(_smoothed_chest_rotation, desired_rotation)

	var final_chest_rotation: Quaternion = _smoothed_chest_rotation
	var desired_head := _position_under_parent(chest_index, rest)

	skeleton.set_bone_global_pose(chest_index, Transform3D(Basis(final_chest_rotation), desired_head))
	

func _update_head_rotation(p: Dictionary) -> void:
	var left_ear: Variant = p.get("left_ear")
	var right_ear: Variant = p.get("right_ear")
	var nose: Variant = p.get("nose")

	if left_ear == null or right_ear == null or nose == null:
		return

	var head_index: int = bone_indices.get("head", -1)
	if head_index == -1:
		return

	var rest: Transform3D = skeleton.get_bone_global_rest(head_index)

	var ear_mid: Vector3 = LandmarkParser.midpoint(left_ear, right_ear)
	var head_right: Vector3 = (right_ear - left_ear).normalized()
	var raw_forward: Vector3 = (nose - ear_mid).normalized()

	var up_hint := head_right.cross(raw_forward)
	if up_hint.length() < 0.00001:
		return

	up_hint = up_hint.normalized()
	var forward_vector := (raw_forward + up_hint * TrackingConfig.HEAD_UP_HINT).normalized()
	var up_vector := forward_vector.cross(head_right).normalized()
	var ortho_right := up_vector.cross(forward_vector).normalized()

	var target_basis := Basis(ortho_right, up_vector, forward_vector)
	var desired_rotation := (target_basis * rest.basis).get_rotation_quaternion()

	_smoothed_head_rotation = _smooth_rotation(_smoothed_head_rotation, desired_rotation)

	var final_head_rotation: Quaternion = _smoothed_head_rotation
	var desired_head_position := _position_under_parent(head_index, rest)

	skeleton.set_bone_global_pose(head_index, Transform3D(Basis(final_head_rotation), desired_head_position))
