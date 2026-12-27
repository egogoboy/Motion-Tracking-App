import json
import socket
import struct
import sys
import time

import cv2
import mediapipe as mp

CAMERA_INDEX = 0
UDP_IP = "127.0.0.1"
UDP_PORT = 5005

TCP_IP = "127.0.0.1"
TCP_PORT = 5006
JPEG_QUALITY = 80

mp_pose = mp.solutions.pose
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def create_tcp_server():
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)

    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((TCP_IP, TCP_PORT))
    server.listen(1)
    server.setblocking(False)

    return server


def accept_tcp_client(server):
    try:
        client, address = server.accept()

        print(f"Godot connected: {address}")

        client.setblocking(False)
        client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

        return client

    except BlockingIOError:
        return None

def check_tcp_connection(client):
    try:
        data = client.recv(1024)

        if not data:
            return False

        return True

    except BlockingIOError:
        return True

    except (ConnectionResetError, BrokenPipeError, OSError):
        return False


def send_video_frame(client, frame, pending_data):
    if pending_data is None:
        success, encoded = cv2.imencode(
            ".jpg",
            frame,
            [cv2.IMWRITE_JPEG_QUALITY, JPEG_QUALITY]
        )

        if not success:
            return None

        jpeg_data = encoded.tobytes()

        header = struct.pack("!I", len(jpeg_data))

        pending_data = header + jpeg_data

    try:
        sent = client.send(pending_data)

        pending_data = pending_data[sent:]

        if not pending_data:
            return None

        return pending_data

    except BlockingIOError:
        return pending_data


def main():
    global CAMERA_INDEX

    tcp_server = create_tcp_server()
    tcp_client = None
    pending_data = None

    DISCONNECT_TIMEOUT = 10.0
    last_disconnect_time = None

    cap = cv2.VideoCapture(CAMERA_INDEX)

    while not cap.isOpened() and CAMERA_INDEX < 3:
        print("Ошибка: не удалось открыть камеру {CAMERA_INDEX}", file=sys.stderr)
        CAMERA_INDEX += 1
        cap = cv2.VideoCapture(CAMERA_INDEX)

    pose = mp_pose.Pose(
        static_image_mode=False,
        model_complexity=1,
        smooth_landmarks=True,
        min_detection_confidence=0.5,
        min_tracking_confidence=0.5
    )

    try:
        while True:
            ret, frame = cap.read()

            if not ret:
                break

            if tcp_client is None:
                tcp_client = accept_tcp_client(tcp_server)

                if tcp_client is not None:
                    last_disconnect_time = None
            elif not check_tcp_connection(tcp_client):
                tcp_client.close()
                tcp_client = None
                pending_data = None

                last_disconnect_time = time.monotonic()

            if last_disconnect_time is not None:
                elapsed = time.monotonic() - last_disconnect_time

                if elapsed >= DISCONNECT_TIMEOUT:
                    break

            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            rgb.flags.writeable = False

            results = pose.process(rgb)

            if results.pose_landmarks and results.pose_world_landmarks:
                image_landmarks = results.pose_landmarks.landmark
                world_landmarks = results.pose_world_landmarks.landmark

                data = {
                    "landmarks": [
                        {
                            "id": i,

                            # Нормализованные координаты изображения
                            "x": round(float(p.x), 4),
                            "y": round(float(p.y), 4),
                            "z": round(float(p.z), 4),

                            # Видимость точки
                            "v": round(float(p.visibility), 2),

                            # Реальные 3D-координаты MediaPipe
                            "wx": round(float(w.x), 4),
                            "wy": round(float(w.y), 4),
                            "wz": round(float(w.z), 4)
                        }
                        for i, (p, w) in enumerate(
                            zip(image_landmarks, world_landmarks)
                        )
                    ]
                }

                message = json.dumps(data).encode("utf-8")
                sock.sendto(message, (UDP_IP, UDP_PORT))

            if tcp_client is not None:
                try:
                    mirrored_frame = cv2.flip(frame, 1)
                    pending_data = send_video_frame(
                        tcp_client,
                        mirrored_frame,
                        pending_data
                    )

                except (ConnectionResetError, BrokenPipeError, OSError):
                    print("Godot disconnected")

                    tcp_client.close()
                    tcp_client = None
                    pending_data = None

            time.sleep(0.005)

    except KeyboardInterrupt:
        pass

    finally:
        if tcp_client is not None:
            tcp_client.close()

        tcp_server.close()
        sock.close()
        cap.release()
        pose.close()


if __name__ == "__main__":
    main()
