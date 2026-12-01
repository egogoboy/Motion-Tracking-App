extends Control

# -------------------------------------------------------------------
# CONFIGURATION
# -------------------------------------------------------------------

const IDLE_LIB: AnimationLibrary = preload("res://assets/animations/Idle.fbx")

const CAM_POS_NORMAL := Vector3(0.75, 1.7, 1.15)
const CAM_ROT_NORMAL := Vector3(-20.0, 45.0, 0.0)

const CAM_POS_CHOOSING := Vector3(2.3, 1.4, 2.4)
const CAM_ROT_CHOOSING := Vector3(-10.0, 45.0, 0.0)

const CAM_POS_TRACKING := Vector3(2.3, 1.4, 2.4)
const CAM_ROT_TRACKING := Vector3(-10.0, 45.0, 0.0)

const PANEL_WIDTH_NORMAL := 244.0
const PANEL_WIDTH_WIDE := 350.0

const BG_INDEX_GRAY := 0
const BG_INDEX_CAMERA := 1

const UDP_PORT := 5005
const MIN_VISIBILITY := 0.40
const SMOOTHING := 0.45

# Blender's original axis correction. Kept unchanged for the first Godot test.
const AXIS_SIGNS := Vector3(-1.0, -1.0, -1.0)

# Blender used 200 / 175 / 175 because its Mixamo armature was scaled by 0.01.
# Godot models are usually in meter-like units, so these are starting values.
# Adjust them if pelvis movement is too large or too small.
const MOVE_SCALE_X := 2.0
const MOVE_SCALE_Y := 1.75
const MOVE_SCALE_Z := 1.75

# Logical names and corresponding bones in the imported Godot Skeleton3D.
# The left/right mapping intentionally preserves the swap in the Blender script.
const BONE_NAMES := {
	"hips": "Hips",
	"spine": "Spine",
	"spine1": "Chest",
	"spine2": "UpperChest",
	"neck": "Neck",
	"head": "Head",

	"right_arm": "LeftUpperArm",
	"right_forearm": "LeftLowerArm",
	"right_hand": "LeftHand",

	"left_arm": "RightUpperArm",
	"left_forearm": "RightLowerArm",
	"left_hand": "RightHand",

	"right_thigh": "LeftUpperLeg",
	"right_leg": "LeftLowerLeg",

	"left_thigh": "RightUpperLeg",
	"left_leg": "RightLowerLeg"
}

# A child bone is used to find the rest direction (head -> child joint).
const BONE_CHILDREN := {
	"spine": "Chest",
	"spine1": "UpperChest",
	"spine2": "Neck",
	"neck": "Head",
	"head": "mixamorig_HeadTop_End",

	"right_arm": "LeftLowerArm",
	"right_forearm": "LeftHand",
	"right_hand": "LeftIndexProximal",

	"left_arm": "RightLowerArm",
	"left_forearm": "RightHand",
	"left_hand": "RightIndexProximal",

	"right_thigh": "LeftLowerLeg",
	"right_leg": "LeftFoot",

	"left_thigh": "RightLowerLeg",
	"left_leg": "RightFoot"
}

const LANDMARKS := {
	"nose": 0,
	"left_ear": 7,
	"right_ear": 8,
	"left_shoulder": 11,
	"right_shoulder": 12,
	"left_elbow": 13,
	"right_elbow": 14,
	"left_wrist": 15,
	"right_wrist": 16,
	"left_pinky": 17,
	"right_pinky": 18,
	"left_index": 19,
	"right_index": 20,
	"left_hip": 23,
	"right_hip": 24,
	"left_knee": 25,
	"right_knee": 26,
	"left_ankle": 27,
	"right_ankle": 28
}

const UPDATE_ORDER := [
	"spine", "spine1", "spine2", "neck", "head",
	"left_arm", "left_forearm", "left_hand",
	"right_arm", "right_forearm", "right_hand",
	"left_thigh", "left_leg",
	"right_thigh", "right_leg"
]

# -------------------------------------------------------------------
# STATE
# -------------------------------------------------------------------

var udp := PacketPeerUDP.new()
var python_pid: int = -1
var is_tracking := false

var current_skeleton: Skeleton3D = null
var current_character: Node3D = null
var bone_indices: Dictionary = {}
var child_bone_indices: Dictionary = {}

var smoothed_directions: Dictionary = {}

var smoothed_hip_position: Variant = null
var base_hip_width: Variant = null
var smoothed_hip_rotation: Variant = null
var smoothed_chest_rotation: Variant = null
var smoothed_head_rotation: Variant = null

# -------------------------------------------------------------------
# SCENE REFERENCES
# -------------------------------------------------------------------

@export var character_models: Array[PackedScene] = []
@export var background_scenes: Array[PackedScene] = []

@onready var button_sound: AudioStreamPlayer = $ButtonPressedPlayer
@onready var panel: PanelContainer = $Background/PanelContainer

@onready var main_container: Control = $Background/PanelContainer/MarginContainer/MainContainer
@onready var main_buttons: Control = $Background/PanelContainer/MarginContainer/MainContainer/MainButtons
@onready var choose_buttons: Control = $Background/PanelContainer/MarginContainer/MainContainer/ChooseButtons

@onready var characters_grid: VBoxContainer = $Background/PanelContainer/MarginContainer/CharacterContainer
@onready var actual_cards_grid: GridContainer = $Background/PanelContainer/MarginContainer/CharacterContainer/CharacterGridContainer

@onready var backgrounds_grid: VBoxContainer = $Background/PanelContainer/MarginContainer/BackgroundContainer
@onready var actual_bg_cards_grid: GridContainer = $Background/PanelContainer/MarginContainer/BackgroundContainer/BackgroundGridContainer

@onready var sub_viewport: SubViewport = $SubViewportContainer/SubViewport
@onready var world_env: WorldEnvironment = $SubViewportContainer/SubViewport/WorldEnvironment
@onready var camera: Camera3D = $SubViewportContainer/SubViewport/WorldEnvironment/Camera3D
@onready var character_holder: Node3D = $SubViewportContainer/SubViewport/WorldEnvironment/CharacterHolder
@onready var background_holder: Node3D = $SubViewportContainer/SubViewport/WorldEnvironment/BackgroundHolder


# -------------------------------------------------------------------
# LIFECYCLE
# -------------------------------------------------------------------

func _ready() -> void:
	_setup_character_cards()
	_setup_background_cards()
	_spawn_character(0)
	_apply_background(BG_INDEX_GRAY)


func _process(_delta: float) -> void:
	if not is_tracking or not udp.is_bound():
		return

	# Drain the queue and process only the newest packet to avoid latency.
	var newest_data: Variant = null

	while udp.get_available_packet_count() > 0:
		var packet := udp.get_packet()
		var parsed: Variant = JSON.parse_string(packet.get_string_from_utf8())

		if typeof(parsed) == TYPE_DICTIONARY:
			newest_data = parsed

	if newest_data != null:
		if newest_data.has("landmarks"):
			_apply_pose_to_character(newest_data["landmarks"])


func _exit_tree() -> void:
	if python_pid != -1:
		OS.kill(python_pid)
		python_pid = -1

	udp.close()


# -------------------------------------------------------------------
# CHARACTER / SKELETON
# -------------------------------------------------------------------

func _setup_character_cards() -> void:
	for i in actual_cards_grid.get_child_count():
		var card := actual_cards_grid.get_child(i)
		if card is BaseButton:
			card.pressed.connect(_on_character_selected.bind(i))


func _spawn_character(index: int) -> void:
	if is_tracking:
		stop_tracking()

	if index < 0 or index >= character_models.size() or not character_models[index]:
		push_warning("Для индекса %d не назначена 3D-модель в character_models." % index)
		return

	for child in character_holder.get_children():
		child.queue_free()

	current_character = null
	current_skeleton = null
	bone_indices.clear()
	child_bone_indices.clear()

	var new_character := character_models[index].instantiate() as Node3D
	if new_character == null:
		push_error("Не удалось создать Node3D из character_models[%d]." % index)
		return

	character_holder.add_child(new_character)
	current_character = new_character

	current_skeleton = _find_skeleton(new_character)

	if current_skeleton == null:
		push_error("Skeleton3D not found in character!")
	else:
		_prepare_bone_map()
		_print_skeleton_info()

	_play_idle_animation(new_character)


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D

	for child in node.get_children():
		var result := _find_skeleton(child)
		if result != null:
			return result

	return null


func _prepare_bone_map() -> void:
	bone_indices.clear()
	child_bone_indices.clear()

	if current_skeleton == null:
		return

	for logical_name in BONE_NAMES:
		var bone_name: String = BONE_NAMES[logical_name]
		var child_name: String = BONE_CHILDREN.get(logical_name, "")

		var bone_index := current_skeleton.find_bone(bone_name)
		var child_index := current_skeleton.find_bone(child_name)

		if bone_index == -1:
			push_warning("Bone not found: " + bone_name)
			continue

		bone_indices[logical_name] = bone_index

		if child_index == -1:
			push_warning("Child bone not found for %s: %s" % [logical_name, child_name])
		else:
			child_bone_indices[logical_name] = child_index


func _print_skeleton_info() -> void:
	print("Skeleton found: ", current_skeleton.name)
	print("Bone count: ", current_skeleton.get_bone_count())
	print("Mapped bones: ", bone_indices.size())
	
	print("Mapped bone directions: ", child_bone_indices.size())

	for logical_name in BONE_NAMES:
		var bone_index: int = bone_indices.get(logical_name, -1)
		var child_index: int = child_bone_indices.get(logical_name, -1)

		print(
			logical_name,
			" -> bone: ", bone_index,
			", child: ", child_index
		)


func _get_animation_player(character: Node3D) -> AnimationPlayer:
	var anim_player := character.find_child("AnimationPlayer", true, false) as AnimationPlayer

	if anim_player == null:
		anim_player = AnimationPlayer.new()
		character.add_child(anim_player)

	return anim_player


func _play_idle_animation(character: Node3D) -> void:
	var anim_player := _get_animation_player(character)
	anim_player.root_node = anim_player.get_path_to(character)

	if anim_player.has_animation_library("custom"):
		anim_player.remove_animation_library("custom")

	anim_player.add_animation_library("custom", IDLE_LIB)

	var anim_list := IDLE_LIB.get_animation_list()
	if not anim_list.is_empty():
		anim_player.play("custom/" + anim_list[0])


func _stop_idle_animation() -> void:
	if current_character == null:
		return

	var anim_player := current_character.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if anim_player != null:
		anim_player.stop()


func _reset_skeleton_pose() -> void:
	if current_skeleton == null:
		return

	current_skeleton.reset_bone_poses()


func _reset_tracking_state() -> void:
	smoothed_directions.clear()
	smoothed_hip_position = null
	base_hip_width = null
	smoothed_hip_rotation = null
	smoothed_chest_rotation = null
	smoothed_head_rotation = null


# -------------------------------------------------------------------
# BACKGROUNDS
# -------------------------------------------------------------------

func _setup_background_cards() -> void:
	for i in actual_bg_cards_grid.get_child_count():
		var card := actual_bg_cards_grid.get_child(i)

		if card is BaseButton:
			var button := card as BaseButton

			if i == BG_INDEX_CAMERA:
				button.disabled = true
				button.tooltip_text = "Захват камеры (в разработке)"
			else:
				button.pressed.connect(_on_background_selected.bind(i))


func _apply_background(index: int) -> void:
	for child in background_holder.get_children():
		child.queue_free()

	sub_viewport.transparent_bg = false

	if index == BG_INDEX_GRAY:
		if world_env and world_env.environment:
			world_env.environment.background_mode = Environment.BG_COLOR
			world_env.environment.background_color = Color(0.3, 0.3, 0.3)

	elif index == BG_INDEX_CAMERA:
		sub_viewport.transparent_bg = true

	else:
		if index < 0 or index >= background_scenes.size() or not background_scenes[index]:
			push_warning("Для кнопки фона №%d не назначена 3D-сцена!" % index)
			return

		if world_env and world_env.environment:
			world_env.environment.background_mode = Environment.BG_SKY

			if world_env.environment.sky == null:
				var sky := Sky.new()
				sky.sky_material = ProceduralSkyMaterial.new()
				world_env.environment.sky = sky

		var new_background := background_scenes[index].instantiate() as Node3D
		background_holder.add_child(new_background)


# -------------------------------------------------------------------
# UI NAVIGATION
# -------------------------------------------------------------------

func open_selection(is_character_mode: bool) -> void:
	main_container.hide()

	var active_grid: Control = characters_grid if is_character_mode else backgrounds_grid
	characters_grid.hide()
	backgrounds_grid.hide()

	active_grid.modulate.a = 0.0
	active_grid.show()

	var tween := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(panel, "custom_minimum_size:x", PANEL_WIDTH_WIDE, 0.4)
	tween.tween_property(camera, "position", CAM_POS_CHOOSING, 0.45)
	tween.tween_property(camera, "rotation_degrees", CAM_ROT_CHOOSING, 0.45)
	tween.tween_property(active_grid, "modulate:a", 1.0, 0.3).set_delay(0.15)


func close_selection() -> void:
	var active_grid: Control = characters_grid if characters_grid.visible else backgrounds_grid

	var tween := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(active_grid, "modulate:a", 0.0, 0.15)
	tween.tween_property(panel, "custom_minimum_size:x", PANEL_WIDTH_NORMAL, 0.4)
	tween.tween_property(camera, "position", CAM_POS_NORMAL, 0.45)
	tween.tween_property(camera, "rotation_degrees", CAM_ROT_NORMAL, 0.45)

	tween.chain().tween_callback(func() -> void:
		characters_grid.hide()
		backgrounds_grid.hide()
		choose_buttons.show()
	)

	main_container.show()


func show_screen(target: Control) -> void:
	main_buttons.hide()
	choose_buttons.hide()
	target.show()


# -------------------------------------------------------------------
# PYTHON / UDP TRACKING
# -------------------------------------------------------------------

func _get_python_executable() -> String:
	var relative_path: String

	if OS.get_name() == "Windows":
		relative_path = "res://python/venv/Scripts/python.exe"
	else:
		relative_path = "res://python/venv/bin/python3"

	return ProjectSettings.globalize_path(relative_path)


func start_tracking() -> void:
	if is_tracking:
		return

	if current_skeleton == null:
		push_error("Cannot start tracking: current character has no Skeleton3D.")
		return

	var python_exe := _get_python_executable()
	var script_path := ProjectSettings.globalize_path("res://python/tracker.py")

	if not FileAccess.file_exists(python_exe):
		push_error("Не найден Python по пути: " + python_exe)
		return

	if not FileAccess.file_exists(script_path):
		push_error("Не найден tracker.py по пути: " + script_path)
		return

	var bind_error := udp.bind(UDP_PORT, "127.0.0.1")
	if bind_error != OK:
		push_error("Не удалось открыть UDP-порт %d. Ошибка: %s" % [UDP_PORT, error_string(bind_error)])
		return

	_reset_tracking_state()
	_stop_idle_animation()
	_reset_skeleton_pose()

	python_pid = OS.create_process(python_exe, [script_path])

	if python_pid == -1:
		udp.close()
		push_error("Ошибка при запуске процесса Python.")
		if current_character != null:
			_play_idle_animation(current_character)
		return

	is_tracking = true

	var tween := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(panel, "modulate:a", 0.0, 0.3)
	tween.tween_property(camera, "position", CAM_POS_TRACKING, 0.6)
	tween.tween_property(camera, "rotation_degrees", CAM_ROT_TRACKING, 0.6)
	tween.chain().tween_callback(panel.hide)


func stop_tracking() -> void:
	if not is_tracking and python_pid == -1:
		return

	is_tracking = false

	if python_pid != -1:
		OS.kill(python_pid)
		python_pid = -1

	udp.close()

	_reset_tracking_state()
	_reset_skeleton_pose()

	if current_character != null:
		_play_idle_animation(current_character)

	panel.show()

	var tween := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(panel, "modulate:a", 1.0, 0.3)
	tween.tween_property(camera, "position", CAM_POS_NORMAL, 0.5)
	tween.tween_property(camera, "rotation_degrees", CAM_ROT_NORMAL, 0.5)


# -------------------------------------------------------------------
# MEDIAPIPE LANDMARKS
# -------------------------------------------------------------------

func _landmark_vector(landmarks: Array, index: int) -> Variant:
	if index < 0 or index >= landmarks.size():
		return null

	var item: Dictionary = landmarks[index]
	var visibility := float(item.get("v", item.get("visibility", 0.0)))

	if visibility < MIN_VISIBILITY:
		return null

	# Current tracker.py sends world coordinates as wx / wy / wz.
	if not item.has("wx") or not item.has("wy") or not item.has("wz"):
		return null

	return Vector3(
		float(item["wx"]) * AXIS_SIGNS.x,
		float(item["wy"]) * AXIS_SIGNS.y,
		float(item["wz"]) * AXIS_SIGNS.z
	)


func _get_landmarks(landmarks: Array) -> Dictionary:
	if landmarks.size() <= 28:
		return {}

	var result: Dictionary = {}

	for key in LANDMARKS:
		result[key] = _landmark_vector(landmarks, LANDMARKS[key])

	return result


func _midpoint(a: Vector3, b: Vector3) -> Vector3:
	return (a + b) * 0.5


func _safe_direction(a: Variant, b: Variant) -> Variant:
	if a == null or b == null:
		return null

	var direction: Vector3 = b - a

	if direction.length() < 0.00001:
		return null

	return direction.normalized()


func _smooth_direction(key: String, direction: Vector3) -> Vector3:
	if not smoothed_directions.has(key):
		smoothed_directions[key] = direction
		return direction

	var previous: Vector3 = smoothed_directions[key]
	var smoothed := previous.lerp(direction, SMOOTHING)

	if smoothed.length() < 0.000001:
		smoothed = direction
	else:
		smoothed = smoothed.normalized()

	smoothed_directions[key] = smoothed
	return smoothed


func _build_targets(p: Dictionary) -> Dictionary:
	var ls: Variant = p["left_shoulder"]
	var rs: Variant = p["right_shoulder"]
	var lh: Variant = p["left_hip"]
	var rh: Variant = p["right_hip"]

	if ls == null or rs == null or lh == null or rh == null:
		return {}

	var shoulder_mid: Vector3 = _midpoint(ls, rs)
	var hip_mid: Vector3 = _midpoint(lh, rh)

	var targets := {
		"spine": _safe_direction(hip_mid, shoulder_mid),
		"spine1": _safe_direction(hip_mid, shoulder_mid),
		"spine2": _safe_direction(hip_mid, shoulder_mid),

		"neck": _safe_direction(shoulder_mid, p["nose"]),
		"head": _safe_direction(shoulder_mid, p["nose"]),

		"left_arm": _safe_direction(ls, p["left_elbow"]),
		"left_forearm": _safe_direction(p["left_elbow"], p["left_wrist"]),
		"right_arm": _safe_direction(rs, p["right_elbow"]),
		"right_forearm": _safe_direction(p["right_elbow"], p["right_wrist"]),

		"left_thigh": _safe_direction(lh, p["left_knee"]),
		"left_leg": _safe_direction(p["left_knee"], p["left_ankle"]),
		"right_thigh": _safe_direction(rh, p["right_knee"]),
		"right_leg": _safe_direction(p["right_knee"], p["right_ankle"])
	}

	var head_direction: Variant = null
	if p["nose"] != null:
		var adjusted_nose: Vector3 = p["nose"] + Vector3(0.0, 0.0, 0.15 * AXIS_SIGNS.z)
		head_direction = _safe_direction(shoulder_mid, adjusted_nose)

	targets["neck"] = head_direction
	targets["head"] = head_direction

	var left_hand_direction: Variant = null
	if p["left_index"] != null and p["left_pinky"] != null and p["left_wrist"] != null:
		left_hand_direction = _safe_direction(
			p["left_wrist"],
			_midpoint(p["left_index"], p["left_pinky"])
		)

	var right_hand_direction: Variant = null
	if p["right_index"] != null and p["right_pinky"] != null and p["right_wrist"] != null:
		right_hand_direction = _safe_direction(
			p["right_wrist"],
			_midpoint(p["right_index"], p["right_pinky"])
		)

	targets["left_hand"] = left_hand_direction
	targets["right_hand"] = right_hand_direction

	return targets


# -------------------------------------------------------------------
# BONE RETARGETING (PORT OF BLENDER set_bone_direction)
# -------------------------------------------------------------------

func _set_bone_direction(logical_name: String, target_direction: Vector3) -> void:
	if current_skeleton == null:
		return

	if not bone_indices.has(logical_name) or not child_bone_indices.has(logical_name):
		return

	var bone_index: int = bone_indices[logical_name]
	var child_index: int = child_bone_indices[logical_name]

	var rest: Transform3D = current_skeleton.get_bone_global_rest(bone_index)
	var child_rest: Transform3D = current_skeleton.get_bone_global_rest(child_index)

	var rest_vector := child_rest.origin - rest.origin
	if rest_vector.length() < 0.00001 or target_direction.length() < 0.00001:
		return

	var rest_direction := rest_vector.normalized()
	target_direction = target_direction.normalized()

	# Same operation as Blender's:
	# delta = rest_direction.rotation_difference(target_direction)
	# desired_rotation = delta.to_matrix() @ rest.to_3x3()
	var delta := Quaternion(rest_direction, target_direction)
	var desired_basis := Basis(delta) * rest.basis

	# Move the child joint with the current parent transform, as in Blender.
	var desired_head := rest.origin
	var parent_index := current_skeleton.get_bone_parent(bone_index)

	if parent_index != -1:
		var parent_rest: Transform3D = current_skeleton.get_bone_global_rest(parent_index)
		var parent_pose: Transform3D = current_skeleton.get_bone_global_pose(parent_index)
		desired_head = parent_pose * parent_rest.affine_inverse() * rest.origin

	var desired_transform := Transform3D(desired_basis, desired_head)

	current_skeleton.set_bone_global_pose(bone_index, desired_transform)


# -------------------------------------------------------------------
# HIPS / CHEST / HEAD (PORT OF BLENDER FUNCTIONS)
# -------------------------------------------------------------------

func _update_hips_transform(landmarks: Array, p: Dictionary) -> void:
	var hips_index: int = bone_indices.get("hips", -1)
	if hips_index == -1:
		return

	var hips_rest: Transform3D = current_skeleton.get_bone_global_rest(hips_index)
	var target_position := Vector3.ZERO

	# Blender used image_landmarks. In the current tracker payload, normalized
	# image x/y are included in the same "landmarks" array.
	if landmarks.size() > 24:
		var p1: Dictionary = landmarks[23]
		var p2: Dictionary = landmarks[24]

		if float(p1.get("v", 0.0)) < 0.15 or float(p2.get("v", 0.0)) < 0.15:
			p1 = landmarks[11]
			p2 = landmarks[12]

		if float(p1.get("v", 0.0)) >= 0.15 and float(p2.get("v", 0.0)) >= 0.15:
			var cx := (float(p1["x"]) + float(p2["x"])) * 0.5 - 0.5
			var cy := (float(p1["y"]) + float(p2["y"])) * 0.5 - 0.5

			var hip_width := Vector2(
				float(p1["x"]) - float(p2["x"]),
				float(p1["y"]) - float(p2["y"])
			).length()

			if base_hip_width == null and hip_width > 0.01:
				base_hip_width = hip_width

			var depth_offset := 0.0
			if base_hip_width != null and hip_width > 0.01:
				depth_offset = (hip_width - float(base_hip_width)) / float(base_hip_width)

			target_position = Vector3(
				cx * AXIS_SIGNS.x * MOVE_SCALE_X,
				-cy * MOVE_SCALE_Y,
				depth_offset * AXIS_SIGNS.z * MOVE_SCALE_Z
			)

	if smoothed_hip_position == null:
		smoothed_hip_position = target_position
	else:
		var previous_position: Vector3 = smoothed_hip_position
		smoothed_hip_position = previous_position.lerp(target_position, SMOOTHING)

	var lh: Variant = p.get("left_hip")
	var rh: Variant = p.get("right_hip")
	var ls: Variant = p.get("left_shoulder")
	var rs: Variant = p.get("right_shoulder")

	var desired_rotation := hips_rest.basis.get_rotation_quaternion()

	if lh != null and rh != null and ls != null and rs != null:
		var hip_right: Vector3 = (rh - lh).normalized()
		var up_vector: Vector3 = (_midpoint(ls, rs) - _midpoint(lh, rh)).normalized()

		var forward_vector := hip_right.cross(up_vector)
		if forward_vector.length() > 0.00001:
			forward_vector = forward_vector.normalized()
			var ortho_right := up_vector.cross(forward_vector).normalized()

			var target_basis := Basis(ortho_right, up_vector, forward_vector)
			desired_rotation = (target_basis * hips_rest.basis).get_rotation_quaternion()

	if smoothed_hip_rotation == null:
		smoothed_hip_rotation = desired_rotation
	else:
		var previous_rotation: Quaternion = smoothed_hip_rotation
		smoothed_hip_rotation = previous_rotation.slerp(
			desired_rotation,
			SMOOTHING
		)

	var final_hip_rotation: Quaternion = smoothed_hip_rotation
	var final_hip_position: Vector3 = smoothed_hip_position

	var hips_transform := Transform3D(
		Basis(final_hip_rotation),
		hips_rest.origin + final_hip_position
	)

	current_skeleton.set_bone_global_pose(hips_index, hips_transform)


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

	var rest: Transform3D = current_skeleton.get_bone_global_rest(chest_index)

	var shoulder_right: Vector3 = (rs - ls).normalized()
	var up_vector: Vector3 = (_midpoint(ls, rs) - _midpoint(lh, rh)).normalized()

	var forward_vector := shoulder_right.cross(up_vector)
	if forward_vector.length() < 0.00001:
		return

	forward_vector = forward_vector.normalized()
	var ortho_right := up_vector.cross(forward_vector).normalized()

	var target_basis := Basis(ortho_right, up_vector, forward_vector)
	var desired_rotation := (target_basis * rest.basis).get_rotation_quaternion()

	if smoothed_chest_rotation == null:
		smoothed_chest_rotation = desired_rotation
	else:
		var previous_rotation: Quaternion = smoothed_chest_rotation
		smoothed_chest_rotation = previous_rotation.slerp(
			desired_rotation,
			SMOOTHING
		)

	var final_chest_rotation: Quaternion = smoothed_chest_rotation

	var desired_head := rest.origin
	var parent_index := current_skeleton.get_bone_parent(chest_index)

	if parent_index != -1:
		var parent_rest: Transform3D = current_skeleton.get_bone_global_rest(parent_index)
		var parent_pose: Transform3D = current_skeleton.get_bone_global_pose(parent_index)
		desired_head = parent_pose * parent_rest.affine_inverse() * rest.origin

	var desired_transform := Transform3D(
		Basis(final_chest_rotation),
		desired_head
	)

	current_skeleton.set_bone_global_pose(chest_index, desired_transform)


func _update_head_rotation(p: Dictionary) -> void:
	var left_ear: Variant = p.get("left_ear")
	var right_ear: Variant = p.get("right_ear")
	var nose: Variant = p.get("nose")

	if left_ear == null or right_ear == null or nose == null:
		return

	var head_index: int = bone_indices.get("head", -1)
	if head_index == -1:
		return

	var rest: Transform3D = current_skeleton.get_bone_global_rest(head_index)

	var ear_mid: Vector3 = _midpoint(left_ear, right_ear)
	var head_right: Vector3 = (right_ear - left_ear).normalized()
	var raw_forward: Vector3 = (nose - ear_mid).normalized()

	var up_hint := head_right.cross(raw_forward)
	if up_hint.length() < 0.00001:
		return

	up_hint = up_hint.normalized()
	var forward_vector := (raw_forward + up_hint * 0.25).normalized()
	var up_vector := forward_vector.cross(head_right).normalized()
	var ortho_right := up_vector.cross(forward_vector).normalized()

	var target_basis := Basis(ortho_right, up_vector, forward_vector)
	var desired_rotation := (target_basis * rest.basis).get_rotation_quaternion()

	if smoothed_head_rotation == null:
		smoothed_head_rotation = desired_rotation
	else:
		var previous_rotation: Quaternion = smoothed_head_rotation
		smoothed_head_rotation = previous_rotation.slerp(
			desired_rotation,
			SMOOTHING
		)

	var final_head_rotation: Quaternion = smoothed_head_rotation

	var desired_head_position := rest.origin
	var parent_index := current_skeleton.get_bone_parent(head_index)

	if parent_index != -1:
		var parent_rest: Transform3D = current_skeleton.get_bone_global_rest(parent_index)
		var parent_pose: Transform3D = current_skeleton.get_bone_global_pose(parent_index)
		desired_head_position = parent_pose * parent_rest.affine_inverse() * rest.origin

	var desired_transform := Transform3D(
		Basis(final_head_rotation),
		desired_head_position
	)

	current_skeleton.set_bone_global_pose(head_index, desired_transform)


# -------------------------------------------------------------------
# APPLY ONE MEDIAPIPE FRAME
# -------------------------------------------------------------------

func _apply_pose_to_character(landmarks: Array) -> void:
	if current_skeleton == null:
		return

	var p := _get_landmarks(landmarks)
	if p.is_empty():
		return
	
	if not p.is_empty():
		print(
			"Shoulder L: ", p["left_shoulder"],
			" | Elbow L: ", p["left_elbow"],
			" | Wrist L: ", p["left_wrist"]
		)	

	_update_hips_transform(landmarks, p)

	var targets := _build_targets(p)

	for logical_name in UPDATE_ORDER:
		var direction: Variant = targets.get(logical_name)

		if direction == null:
			continue

		var smoothed_direction: Vector3 = _smooth_direction(
			logical_name,
			direction
		)

		_set_bone_direction(logical_name, smoothed_direction)

		if logical_name == "spine2":
			_update_chest_rotation(p)

		if logical_name == "head":
			_update_head_rotation(p)


# -------------------------------------------------------------------
# SIGNAL HANDLERS
# -------------------------------------------------------------------

func _on_character_selected(index: int) -> void:
	button_sound.play()
	_spawn_character(index)


func _on_background_selected(index: int) -> void:
	button_sound.play()
	_apply_background(index)


func _on_start_button_pressed() -> void:
	button_sound.play()
	show_screen(choose_buttons)


func _on_settings_button_pressed() -> void:
	button_sound.play()


func _on_about_button_pressed() -> void:
	button_sound.play()


func _on_exit_button_pressed() -> void:
	button_sound.play()
	await button_sound.finished
	get_tree().quit()


func _on_start_tracking_button_pressed() -> void:
	button_sound.play()

	if not is_tracking:
		start_tracking()
	else:
		stop_tracking()


func _on_back_button_pressed() -> void:
	button_sound.play()
	show_screen(main_buttons)


func _on_character_button_pressed() -> void:
	button_sound.play()
	open_selection(true)


func _on_background_button_pressed() -> void:
	button_sound.play()
	open_selection(false)


func _on_characters_back_button_pressed() -> void:
	button_sound.play()
	close_selection()


func _on_backgrounds_back_button_pressed() -> void:
	button_sound.play()
	close_selection()


func _input(event: InputEvent) -> void:
	if is_tracking and event.is_action_pressed("ui_cancel"):
		stop_tracking()
