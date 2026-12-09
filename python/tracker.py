
import json
import socket
import sys
import time

import cv2
import mediapipe as mp

CAMERA_INDEX = 0
UDP_IP = "127.0.0.1"
UDP_PORT = 5005

mp_pose = mp.solutions.pose
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def main():
    global CAMERA_INDEX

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

            time.sleep(0.005)

    except KeyboardInterrupt:
        pass

    finally:
        sock.close()
        cap.release()
        pose.close()


if __name__ == "__main__":
    main()

