class_name PoseValidator
extends RefCounted
## Validates MediaPipe pose geometry and temporal consistency.

enum State {
	VALID,
	SUSPICIOUS,
	RECOVERING
}

# Geometry
const INVERTED_POSE_MARGIN := 0.05

# Temporal validation
const MAX_LANDMARK_SPEED := 5.0
const MAX_SUSPICIOUS_FRAMES := 3
const STABLE_FRAMES_REQUIRED := 5

# Landmark indices used for validation.
const TRACKED_LANDMARKS := [
	0,  # Nose
	11, 12,  # Shoulders
	23, 24,  # Hips
	25, 26,  # Knees
	27, 28   # Ankles
]

var state: State = State.VALID

var _previous_landmarks: Dictionary = {}
var _suspicious_landmarks: Dictionary = {}

var _suspicious_count := 0
var _stable_count := 0


func reset() -> void:
	state = State.VALID
	_previous_landmarks.clear()
	_suspicious_landmarks.clear()
	_suspicious_count = 0
	_stable_count = 0


## Returns true when the current frame can be applied to the skeleton.
func validate(landmarks: Array, delta: float) -> bool:
	var current := _extract_landmarks(landmarks)

	if current.is_empty():
		return _handle_invalid_frame()

	if not _has_required_landmarks(current):
		return _handle_invalid_frame()

	if state == State.RECOVERING:
		return _handle_recovery(current)

	var geometry_valid := _is_geometry_valid(current)

	if not geometry_valid:
		return _handle_suspicious(current, "Invalid pose geometry")

	var speed_valid := _is_speed_valid(current, delta)

	if not speed_valid:
		return _handle_suspicious(current, "Excessive landmark speed")

	if state == State.SUSPICIOUS:
		# A suspicious frame was followed by a valid one.
		# Resume tracking using the last accepted position.
		print("Pose validation: anomaly rejected")
		_suspicious_count = 0
		_suspicious_landmarks.clear()
		state = State.VALID

	_previous_landmarks = current
	return true


func _extract_landmarks(landmarks: Array) -> Dictionary:
	var result := {}

	for index in TRACKED_LANDMARKS:
		if index >= landmarks.size():
			continue

		var point: Dictionary = landmarks[index]
		var visibility := float(point.get("v", point.get("visibility", 0.0)))

		if visibility < TrackingConfig.MIN_VISIBILITY:
			continue

		result[index] = Vector2(
			float(point["x"]),
			float(point["y"])
		)

	return result


func _has_required_landmarks(points: Dictionary) -> bool:
	var required := [0, 11, 12, 23, 24]

	for index in required:
		if not points.has(index):
			return false

	return true


func _is_geometry_valid(points: Dictionary) -> bool:
	# Check whether both ankles are above the nose.
	if not (
		points.has(27)
		and points.has(28)
		and points.has(0)
	):
		return true

	var nose_y: float = points[0].y
	var left_ankle_y: float = points[27].y
	var right_ankle_y: float = points[28].y

	var both_legs_above_head := (
		left_ankle_y < nose_y - INVERTED_POSE_MARGIN
		and right_ankle_y < nose_y - INVERTED_POSE_MARGIN
	)

	if not both_legs_above_head:
		return true

	# Allow a genuinely inverted person.
	var hips_above_shoulders : bool = (
		points[23].y < points[11].y
		and points[24].y < points[12].y
	)

	return hips_above_shoulders


func _is_speed_valid(current: Dictionary, delta: float) -> bool:
	if _previous_landmarks.is_empty() or delta <= 0.0:
		return true

	var excessive_count := 0
	var comparable_count := 0

	for index in TRACKED_LANDMARKS:
		if not current.has(index) or not _previous_landmarks.has(index):
			continue

		var movement: Vector2 = current[index] - _previous_landmarks[index]
		var speed := movement.length() / delta

		comparable_count += 1

		if speed > MAX_LANDMARK_SPEED:
			excessive_count += 1

	# Require several landmarks to exhibit excessive speed.
	# A single misplaced joint should not invalidate the entire frame.
	return not (
		comparable_count >= 5
		and excessive_count >= 3
	)


func _handle_invalid_frame() -> bool:
	if state == State.RECOVERING:
		_stable_count = 0
		return false

	state = State.RECOVERING
	_stable_count = 0
	_suspicious_count = 0

	_previous_landmarks.clear()
	_suspicious_landmarks.clear()

	print("Pose validation: tracking lost")
	return false


func _handle_suspicious(points: Dictionary, reason: String) -> bool:
	_suspicious_count += 1

	if state != State.SUSPICIOUS:
		state = State.SUSPICIOUS
		print("Pose validation: ", reason)

	if _suspicious_count >= MAX_SUSPICIOUS_FRAMES:
		state = State.RECOVERING
		_stable_count = 0
		_previous_landmarks.clear()
		_suspicious_landmarks.clear()

		print("Pose validation: recovery started")

	return false


func _handle_recovery(current: Dictionary) -> bool:
	if not _is_geometry_valid(current):
		_stable_count = 0
		return false

	# During recovery, compare frames against each other,
	# not against the old position.
	if not _suspicious_landmarks.is_empty():
		if not _is_speed_valid_against(current, _suspicious_landmarks):
			_stable_count = 0
			_suspicious_landmarks = current
			return false

	_stable_count += 1
	_suspicious_landmarks = current

	if _stable_count < STABLE_FRAMES_REQUIRED:
		return false

	print("Pose validation: tracking recovered")

	state = State.VALID
	_previous_landmarks = current

	_suspicious_count = 0
	_stable_count = 0
	_suspicious_landmarks.clear()

	return true


func _is_speed_valid_against(current: Dictionary, previous: Dictionary) -> bool:
	var excessive_count := 0
	var comparable_count := 0

	for index in TRACKED_LANDMARKS:
		if not current.has(index) or not previous.has(index):
			continue

		var movement: Vector2 = current[index] - previous[index]

		comparable_count += 1

		# Recovery uses a per-frame displacement threshold.
		if movement.length() > MAX_LANDMARK_SPEED / 30.0:
			excessive_count += 1

	return not (
		comparable_count >= 5
		and excessive_count >= 3
	)
