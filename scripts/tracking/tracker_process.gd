class_name TrackerProcess
extends Node
## Launches tracker.py and receives its JSON frames over UDP.
## Knows nothing about skeletons: it only emits `frame_received`.

signal frame_received(landmarks: Array)

var running := false

var _udp := PacketPeerUDP.new()
var _python_pid: int = -1

var _video_stream_receiver: VideoStreamReceiver = VideoStreamReceiver.new()


func _ready() -> void:
	set_process(false)
	
	
func setup(video_display: TextureRect) -> void:
	_video_stream_receiver.display = video_display
	add_child(_video_stream_receiver)


func _exit_tree() -> void:
	stop()
	

func run_python_process() -> bool:
	var python_exe := _get_python_executable()
	var script_path := ProjectSettings.globalize_path(TrackingConfig.PYTHON_SCRIPT)

	if not FileAccess.file_exists(python_exe):
		push_error("Не найден Python по пути: " + python_exe)
		return false

	if not FileAccess.file_exists(script_path):
		push_error("Не найден tracker.py по пути: " + script_path)
		return false

	var bind_error := _udp.bind(TrackingConfig.UDP_PORT, TrackingConfig.UDP_HOST)
	if bind_error != OK:
		push_error("Не удалось открыть UDP-порт %d. Ошибка: %s" % [TrackingConfig.UDP_PORT, error_string(bind_error)])
		return false

	_python_pid = OS.create_process(python_exe, [script_path])

	if _python_pid == -1:
		_udp.close()
		push_error("Ошибка при запуске процесса Python.")
		return false
	
	if _video_stream_receiver != null:
		_video_stream_receiver.connect_to_server()
	
	return true

func stop_python_process() -> void:
	if _python_pid != -1:
		OS.kill(_python_pid)
		_python_pid = -1

	_udp.close()
	
	if _video_stream_receiver != null:
		_video_stream_receiver.disconnect_from_server()


## Returns true if the Python process started and the UDP socket is bound.
func start() -> bool:
	if running:
		return true

	running = true
	set_process(true)
	
	return true


func stop() -> void:
	if not running and _python_pid == -1:
		return

	running = false
	set_process(false)


func _process(_delta: float) -> void:
	if not running or not _udp.is_bound():
		return

	# Drain the queue and process only the newest packet to avoid latency.
	var newest_data: Variant = null

	while _udp.get_available_packet_count() > 0:
		var packet := _udp.get_packet()
		var parsed: Variant = JSON.parse_string(packet.get_string_from_utf8())

		if typeof(parsed) == TYPE_DICTIONARY:
			newest_data = parsed

	if newest_data != null and newest_data.has("landmarks"):
		var landmarks: Variant = newest_data["landmarks"]
		if typeof(landmarks) == TYPE_ARRAY:
			frame_received.emit(landmarks, _delta)


func _get_python_executable() -> String:
	var relative_path: String

	if OS.get_name() == "Windows":
		relative_path = TrackingConfig.PYTHON_EXE_WINDOWS
	else:
		relative_path = TrackingConfig.PYTHON_EXE_UNIX

	return ProjectSettings.globalize_path(relative_path)
