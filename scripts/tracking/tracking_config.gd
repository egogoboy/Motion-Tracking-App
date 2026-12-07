class_name TrackingConfig
extends RefCounted
## Tunable numbers and paths for the Python/MediaPipe tracking pipeline.
## Change values here; nothing else in the code should hold magic numbers.

# --- Python process / UDP --------------------------------------------------

const UDP_HOST := "127.0.0.1"
const UDP_PORT := 5005

const PYTHON_SCRIPT := "res://python/tracker.py"
const PYTHON_EXE_WINDOWS := "res://python/venv/Scripts/python.exe"
const PYTHON_EXE_UNIX := "res://python/venv/bin/python3"

# --- Landmark filtering / smoothing ----------------------------------------

const MIN_VISIBILITY := 0.40
const SMOOTHING := 0.45

# Blender's original axis correction. Kept unchanged for the first Godot test.
const AXIS_SIGNS := Vector3(-1.0, -1.0, -1.0)

# --- Hips movement ---------------------------------------------------------

# Blender used 200 / 175 / 175 because its Mixamo armature was scaled by 0.01.
# Godot models are usually in meter-like units, so these are starting values.
# Adjust them if pelvis movement is too large or too small.
const MOVE_SCALE_X := 2.0
const MOVE_SCALE_Y := 1.75
const MOVE_SCALE_Z := 1.75

# Hip landmarks below this visibility are replaced by the shoulders.
const HIP_MIN_VISIBILITY := 0.15
# Hip width (normalized image units) below this is treated as noise.
const HIP_MIN_WIDTH := 0.01

# --- Head ------------------------------------------------------------------

# The nose is pushed this far along Z before computing the neck/head direction.
const NOSE_Z_OFFSET := 0.15
# How much of the "up hint" is mixed into the head forward vector.
const HEAD_UP_HINT := 0.25
