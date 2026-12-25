extends Node
class_name VideoStreamReceiver

signal connected
signal disconnected
signal frame_received

const SERVER_IP := "127.0.0.1"
const SERVER_PORT := 5006

const MAX_FRAME_SIZE := 10 * 1024 * 1024

var tcp := StreamPeerTCP.new()

var buffer := PackedByteArray()
var expected_frame_size := -1

var image_texture: ImageTexture

var should_be_connected = false
var reconnect_timer = 0.0

@export var display: TextureRect


func connect_to_server() -> void:
	var error = tcp.connect_to_host(SERVER_IP, SERVER_PORT)
	
	should_be_connected = true

	if error != OK:
		push_error("TCP connection error: %s" % error)
		return
	else:
		print("Connected to the TCP server")


func disconnect_from_server() -> void:
	tcp.disconnect_from_host()

	buffer.clear()
	expected_frame_size = -1
	image_texture = null
	
	should_be_connected = false


func _process(_delta: float) -> void:
	tcp.poll()
	
	match tcp.get_status():
		StreamPeerTCP.STATUS_CONNECTED:
			receive_data()

		StreamPeerTCP.STATUS_ERROR:
			handle_disconnect()
		
		StreamPeerTCP.STATUS_NONE:
			if should_be_connected:
				reconnect_timer -= _delta
				if reconnect_timer <= 0.0:
					reconnect_timer = 0.5
					tcp.connect_to_host(SERVER_IP, SERVER_PORT)


func receive_data() -> void:
	var available := tcp.get_available_bytes()

	if available > 0:
		var result := tcp.get_partial_data(available)

		if result[0] != OK:
			handle_disconnect()
			return
		
		buffer.append_array(result[1])

	process_buffer()


func process_buffer() -> void:
	while true:

		# Получаем размер следующего JPEG
		if expected_frame_size == -1:

			if buffer.size() < 4:
				return

			expected_frame_size = (
				(int(buffer[0]) << 24) |
				(int(buffer[1]) << 16) |
				(int(buffer[2]) << 8) |
				int(buffer[3])
			)

			buffer = buffer.slice(4)

			if expected_frame_size <= 0 or expected_frame_size > MAX_FRAME_SIZE:
				handle_disconnect()
				return

		# Ждём получения полного изображения
		if buffer.size() < expected_frame_size:
			return

		var jpeg_data := buffer.slice(0, expected_frame_size)

		buffer = buffer.slice(expected_frame_size)
		expected_frame_size = -1

		process_frame(jpeg_data)


func process_frame(jpeg_data: PackedByteArray) -> void:
	var image := Image.new()

	var error := image.load_jpg_from_buffer(jpeg_data)

	if error != OK:
		push_warning("Failed to decode JPEG frame")
		return
	
	if image_texture == null:
		image_texture = ImageTexture.create_from_image(image)
	else:
		if (
			image_texture.get_width() != image.get_width() or
			image_texture.get_height() != image.get_height()
		):
			image_texture = ImageTexture.create_from_image(image)
		else:
			image_texture.update(image)
			
	frame_received.emit()
	
	display.texture = image_texture


func handle_disconnect() -> void:
	tcp.disconnect_from_host()

	buffer.clear()
	expected_frame_size = -1
	image_texture = null

	disconnected.emit()
