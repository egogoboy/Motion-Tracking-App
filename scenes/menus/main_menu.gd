extends Control
## Main menu: button handlers, screen switching and wiring between the
## managers. Logic lives elsewhere:
##   CharacterManager / BackgroundManager  -> scene content
##   MenuCamera                            -> camera + panel tweens
##   TrackerProcess                        -> python + UDP, emits frame_received
##   PoseRetargeter                        -> landmarks -> bone poses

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

@onready var about_container: Control = $Background/PanelContainer/MarginContainer/AboutContainer

@onready var video_display: TextureRect = $VideoDisplay

# -------------------------------------------------------------------
# COMPONENTS
# -------------------------------------------------------------------

var character_manager := CharacterManager.new()
var background_manager := BackgroundManager.new()
var retargeter := PoseRetargeter.new()
var tracker := TrackerProcess.new()
var menu_camera := MenuCamera.new()
var overlay_positioner := OverlayPositioner.new()
var _video_stream_receiver: VideoStreamReceiver = VideoStreamReceiver.new()
var ground_positioner := GroundPositioner.new()
var character_id := 0

var python_process_running = false

# -------------------------------------------------------------------
# LIFECYCLE
# -------------------------------------------------------------------

func _ready() -> void:
	# Nodes must be in the tree before use (tracker needs _process, camera needs tweens).
	add_child(tracker)
	add_child(menu_camera)
	
	tracker.setup(video_display)

	menu_camera.setup(panel, camera)
	character_manager.setup(character_holder, character_models)
	background_manager.setup(background_holder, sub_viewport, world_env, background_scenes, retargeter)

	# New character -> rebuild bone map. New UDP frame -> move the skeleton.
	character_manager.skeleton_changed.connect(_on_skeleton_changed)
	tracker.frame_received.connect(_on_tracking_frame)

	_setup_character_cards()
	_setup_background_cards()
	_spawn_character(0)
	background_manager.apply(BackgroundManager.INDEX_GRAY)
	
	python_process_running = tracker.run_python_process()
	
	overlay_positioner.setup(camera, character_holder, video_display)
	

func _exit_tree() -> void:
	tracker.stop_python_process()


func _input(event: InputEvent) -> void:
	if tracker.running and event.is_action_pressed("ui_cancel"):
		stop_tracking()


func _on_skeleton_changed(new_skeleton: Skeleton3D) -> void:
	retargeter.setup(new_skeleton)
	overlay_positioner.set_skeleton(new_skeleton)
	ground_positioner.setup(character_holder, new_skeleton)


func _on_tracking_frame(landmarks: Array, delta: float) -> void:
	var valid := retargeter.apply(landmarks, delta)
	if not valid:
		return
	if retargeter.overlay_mode:
		overlay_positioner.apply(landmarks, delta)
	else:
		ground_positioner.update_ground_position(delta)


# -------------------------------------------------------------------
# CHARACTER / BACKGROUND CARDS
# -------------------------------------------------------------------

func _setup_character_cards() -> void:
	for i in actual_cards_grid.get_child_count():
		var card := actual_cards_grid.get_child(i)
		if card is BaseButton:
			card.pressed.connect(_on_character_selected.bind(i))


func _setup_background_cards() -> void:
	for i in actual_bg_cards_grid.get_child_count():
		var card := actual_bg_cards_grid.get_child(i)

		if card is BaseButton:
			var button := card as BaseButton
			button.pressed.connect(_on_background_selected.bind(i))


func _spawn_character(index: int) -> void:
	# Tracking drives the old skeleton, so it has to stop before it disappears.
	if tracker.running:
		stop_tracking()

	character_manager.spawn(index)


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

	menu_camera.to_choosing(active_grid)


func close_selection() -> void:
	var active_grid: Control = characters_grid if characters_grid.visible else backgrounds_grid

	menu_camera.to_normal(active_grid, _on_selection_closed)

	main_container.show()


func _on_selection_closed() -> void:
	characters_grid.hide()
	backgrounds_grid.hide()
	choose_buttons.show()


func show_screen(target: Control) -> void:
	main_buttons.hide()
	choose_buttons.hide()
	target.show()


# -------------------------------------------------------------------
# TRACKING
# -------------------------------------------------------------------

func start_tracking() -> void:
	if tracker.running:
		return

	if character_manager.skeleton == null:
		push_error("Cannot start tracking: current character has no Skeleton3D.")
		return

	if not tracker.start():
		return
	
	if not python_process_running:
		return

	retargeter.reset_state()
	character_manager.stop_idle()
	retargeter.reset_pose()
	overlay_positioner.reset()

	menu_camera.to_tracking()


func stop_tracking() -> void:
	if not tracker.running:
		return

	tracker.stop()
	
	overlay_positioner.reset()

	retargeter.reset_state()
	retargeter.reset_pose()
	
	character_manager.play_idle()

	menu_camera.from_tracking()


# -------------------------------------------------------------------
# SIGNAL HANDLERS
# (names are connected to buttons in the scene - do not rename)
# -------------------------------------------------------------------

func _on_character_selected(index: int) -> void:
	button_sound.play()
	_spawn_character(index)
	overlay_positioner.character_id = index
	print("main menu:", index)


func _on_background_selected(index: int) -> void:
	button_sound.play()
	background_manager.apply(index)


func _on_start_button_pressed() -> void:
	button_sound.play()
	show_screen(choose_buttons)


func _on_settings_button_pressed() -> void:
	button_sound.play()


func _on_about_button_pressed() -> void:
	button_sound.play()
	main_container.hide()
	about_container.show()


func _on_exit_button_pressed() -> void:
	button_sound.play()
	await button_sound.finished
	get_tree().quit()


func _on_start_tracking_button_pressed() -> void:
	button_sound.play()

	if not tracker.running:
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


func _on_about_back_button_pressed() -> void:
	button_sound.play()
	about_container.hide()
	main_container.show()
