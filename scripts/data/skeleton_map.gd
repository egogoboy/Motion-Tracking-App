class_name SkeletonMap
extends RefCounted
## Pure data: how MediaPipe landmarks and logical bone names map to the
## Mixamo skeleton. For a model with different bone names, edit only this file.

# Logical names and corresponding bones in the imported Godot Skeleton3D.
# The left/right mapping intentionally preserves the swap in the Blender script
# (the character mirrors the user, like a mirror).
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

# MediaPipe pose landmark indices.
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

# Parents must come before children: each bone's position is derived from
# its parent's already-updated pose.
const UPDATE_ORDER := [
	"spine", "spine1", "spine2", "neck", "head",
	"left_arm", "left_forearm", "left_hand",
	"right_arm", "right_forearm", "right_hand",
	"left_thigh", "left_leg",
	"right_thigh", "right_leg"
]
