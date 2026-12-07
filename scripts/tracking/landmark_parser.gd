class_name LandmarkParser
extends RefCounted
## Stateless helpers: raw MediaPipe packet -> Vector3 landmarks -> bone
## target directions. No skeleton, no smoothing, no side effects.

const REQUIRED_LANDMARK_COUNT := 29


static func landmark_vector(landmarks: Array, index: int) -> Variant:
	if index < 0 or index >= landmarks.size():
		return null

	var item: Dictionary = landmarks[index]
	var visibility := float(item.get("v", item.get("visibility", 0.0)))

	if visibility < TrackingConfig.MIN_VISIBILITY:
		return null

	# Current tracker.py sends world coordinates as wx / wy / wz.
	if not item.has("wx") or not item.has("wy") or not item.has("wz"):
		return null

	return Vector3(
		float(item["wx"]) * TrackingConfig.AXIS_SIGNS.x,
		float(item["wy"]) * TrackingConfig.AXIS_SIGNS.y,
		float(item["wz"]) * TrackingConfig.AXIS_SIGNS.z
	)


## Returns { "left_shoulder": Vector3 | null, ... } or {} if the packet is too short.
static func get_landmarks(landmarks: Array) -> Dictionary:
	if landmarks.size() < REQUIRED_LANDMARK_COUNT:
		return {}

	var result: Dictionary = {}

	for key in SkeletonMap.LANDMARKS:
		result[key] = landmark_vector(landmarks, SkeletonMap.LANDMARKS[key])

	return result


static func midpoint(a: Vector3, b: Vector3) -> Vector3:
	return (a + b) * 0.5


## Normalized direction a -> b, or null if a point is missing / points coincide.
static func safe_direction(a: Variant, b: Variant) -> Variant:
	if a == null or b == null:
		return null

	var direction: Vector3 = b - a

	if direction.length() < 0.00001:
		return null

	return direction.normalized()


## Builds { logical_bone_name: direction | null } from the landmark dictionary.
static func build_targets(p: Dictionary) -> Dictionary:
	var ls: Variant = p["left_shoulder"]
	var rs: Variant = p["right_shoulder"]
	var lh: Variant = p["left_hip"]
	var rh: Variant = p["right_hip"]

	if ls == null or rs == null or lh == null or rh == null:
		return {}

	var shoulder_mid: Vector3 = midpoint(ls, rs)
	var hip_mid: Vector3 = midpoint(lh, rh)

	var targets := {
		"spine": safe_direction(hip_mid, shoulder_mid),
		"spine1": safe_direction(hip_mid, shoulder_mid),
		"spine2": safe_direction(hip_mid, shoulder_mid),

		"left_arm": safe_direction(ls, p["left_elbow"]),
		"left_forearm": safe_direction(p["left_elbow"], p["left_wrist"]),
		"right_arm": safe_direction(rs, p["right_elbow"]),
		"right_forearm": safe_direction(p["right_elbow"], p["right_wrist"]),

		"left_thigh": safe_direction(lh, p["left_knee"]),
		"left_leg": safe_direction(p["left_knee"], p["left_ankle"]),
		"right_thigh": safe_direction(rh, p["right_knee"]),
		"right_leg": safe_direction(p["right_knee"], p["right_ankle"])
	}

	# Neck and head share one direction: shoulders -> nose (nose nudged along Z).
	var head_direction: Variant = null
	if p["nose"] != null:
		var adjusted_nose: Vector3 = p["nose"] + Vector3(0.0, 0.0, TrackingConfig.NOSE_Z_OFFSET * TrackingConfig.AXIS_SIGNS.z)
		head_direction = safe_direction(shoulder_mid, adjusted_nose)

	targets["neck"] = head_direction
	targets["head"] = head_direction

	# Hands: wrist -> midpoint between index and pinky knuckles.
	var left_hand_direction: Variant = null
	if p["left_index"] != null and p["left_pinky"] != null and p["left_wrist"] != null:
		left_hand_direction = safe_direction(
			p["left_wrist"],
			midpoint(p["left_index"], p["left_pinky"])
		)

	var right_hand_direction: Variant = null
	if p["right_index"] != null and p["right_pinky"] != null and p["right_wrist"] != null:
		right_hand_direction = safe_direction(
			p["right_wrist"],
			midpoint(p["right_index"], p["right_pinky"])
		)

	targets["left_hand"] = left_hand_direction
	targets["right_hand"] = right_hand_direction

	return targets
