class_name GroundPositioner
extends RefCounted

const POSITION_SMOOTHING := 10.0

var character_holder: Node3D
var skeleton: Skeleton3D

var _left_foot_idx := -1
var _right_foot_idx := -1

var _smoothed_correction := 0.0

var _correction_delta := 0.025


func setup(
	new_character_holder: Node3D,
	new_skeleton: Skeleton3D
) -> void:
	character_holder = new_character_holder
	skeleton = new_skeleton

	_left_foot_idx = skeleton.find_bone("LeftFoot")
	_right_foot_idx = skeleton.find_bone("RightFoot")

	_smoothed_correction = 0.0


func update_ground_position(delta: float) -> void:
	if not is_instance_valid(skeleton):
		return

	if _left_foot_idx == -1 or _right_foot_idx == -1:
		return

	var left_foot := _get_foot_world_position(_left_foot_idx)
	var right_foot := _get_foot_world_position(_right_foot_idx)

	var lowest_foot_y := minf(left_foot.y, right_foot.y)

	var correction := -lowest_foot_y

	var weight := 1.0 - exp(-POSITION_SMOOTHING * delta)

	character_holder.global_position.y += correction * weight + _correction_delta


func _get_foot_world_position(bone_idx: int) -> Vector3:
	var pose := skeleton.get_bone_global_pose(bone_idx)

	return (skeleton.global_transform * pose).origin
