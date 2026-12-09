# Godot Motion Tracking App

A study project developed as part of a Bachelor's degree coursework.

<img width="540" height="304" alt="output" src="https://github.com/user-attachments/assets/823a47df-eb1d-4536-8971-eeed625592d9" />


## Technologies

- **Godot Engine and GDScript** – graphical user interface, 3D rendering, and character animation.
- **Python, OpenCV, and MediaPipe** – video capture and real-time human pose estimation.

## Architecture

1. **Video capture (Python/OpenCV)** – captures frames from the camera.
2. **Pose estimation (Python/MediaPipe)** – processes video frames and extracts 3D human pose landmarks.
3. **Data transmission (Python/UDP)** – sends pose data to the Godot application over a local UDP connection.
4. **Pose retargeting (Godot/GDScript)** – receives and parses the data, maps pose landmarks to the character's skeleton, and updates bone transforms.
5. **Rendering (Godot)** – displays the animated 3D character.
