class_name CharacterManager
extends RefCounted
## Spawns character models into a holder node, finds their Skeleton3D and
## controls the idle animation. Does not know anything about tracking.

## Emitted after every spawn attempt that changed the scene (null = no skeleton).
signal skeleton_changed(new_skeleton: Skeleton3D)

const IDLE_LIB: AnimationLibrary = preload("res://assets/animations/Idle.fbx")

var character: Node3D = null
var skeleton: Skeleton3D = null

var _holder: Node3D = null
var _models: Array[PackedScene] = []


func setup(holder: Node3D, models: Array[PackedScene]) -> void:
	_holder = holder
	_models = models


## Returns true if a new character was created.
func spawn(index: int) -> bool:
	if index < 0 or index >= _models.size() or not _models[index]:
		push_warning("Для индекса %d не назначена 3D-модель в character_models." % index)
		return false

	for child in _holder.get_children():
		child.queue_free()

	character = null
	skeleton = null

	var new_character := _models[index].instantiate() as Node3D
	if new_character == null:
		push_error("Не удалось создать Node3D из character_models[%d]." % index)
		skeleton_changed.emit(null)
		return false

	_holder.add_child(new_character)
	character = new_character

	skeleton = find_skeleton(new_character)

	if skeleton == null:
		push_error("Skeleton3D not found in character!")

	skeleton_changed.emit(skeleton)

	play_idle()
	return true


static func find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D

	for child in node.get_children():
		var result := find_skeleton(child)
		if result != null:
			return result

	return null


# -------------------------------------------------------------------
# IDLE ANIMATION
# -------------------------------------------------------------------

func play_idle() -> void:
	if character == null:
		return

	var anim_player := _get_animation_player(character)
	anim_player.root_node = anim_player.get_path_to(character)

	if anim_player.has_animation_library("custom"):
		anim_player.remove_animation_library("custom")

	anim_player.add_animation_library("custom", IDLE_LIB)

	var anim_list := IDLE_LIB.get_animation_list()
	if not anim_list.is_empty():
		anim_player.play("custom/" + anim_list[0])


## Must be called before tracking: the animation would overwrite bone poses
## every frame and fight the manual set_bone_global_pose calls.
func stop_idle() -> void:
	if character == null:
		return

	var anim_player := character.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if anim_player != null:
		anim_player.stop()


func _get_animation_player(target: Node3D) -> AnimationPlayer:
	var anim_player := target.find_child("AnimationPlayer", true, false) as AnimationPlayer

	if anim_player == null:
		anim_player = AnimationPlayer.new()
		target.add_child(anim_player)

	return anim_player
