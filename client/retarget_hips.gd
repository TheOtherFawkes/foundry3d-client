extends SkeletonModifier3D
# Sits on the animated skeleton after its RetargetModifier3D (auto_rig.gd retarget),
# so it runs once the pose has been copied onto `body`: scales the body's hip
# movement away from its rest by `ratio` (body hip height / animated rig's), so
# the feet stay on the ground on longer or shorter legs. (A modifier on the body
# itself runs too early: the copy writes over it.)

var body: Skeleton3D
var bone := ""
var ratio := 1.0


func _process_modification_with_delta(_delta: float) -> void:
	if body == null or bone == "" or is_equal_approx(ratio, 1.0):
		return
	var i := body.find_bone(bone)
	if i < 0:
		return
	var rest := body.get_bone_rest(i).origin
	body.set_bone_pose_position(i, rest + (body.get_bone_pose_position(i) - rest) * ratio)
