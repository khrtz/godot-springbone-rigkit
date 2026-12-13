extends Node3D
## A procedural stand-in figure for the demo and the tests: a Skeleton3D with hips, spine, head and
## two legs (thigh, shin, foot), drawn with capsules on BoneAttachment3D nodes, and a skirt of
## 12 bone chains x 5 bones hanging from the hips, skinned to a generated cloth mesh.
## Units are metres; the figure faces +Z and stands on y = 0.
##
## Skirt bones are named skirt_cNN_K (NN = column 00..11 from the front, K = 1..5 from the waist),
## so a chain group can find them with the regexes in demo/skirt_rig.json. No leg bone carries any
## skirt weight: the skirt moves only through its own chains.

const HIP_HEIGHT := 0.95
const HIP_HALF_WIDTH := 0.09
const THIGH_LEN := 0.44
const SHIN_LEN := 0.42
const THIGH_RADIUS := 0.065
const SHIN_RADIUS := 0.05
const SKIRT_COLUMNS := 12
const SKIRT_BONES := 5
const SKIRT_BONE_LEN := 0.11
const SKIRT_TOP_RADIUS := 0.165
const SKIRT_TOP_DROP := 0.03
const SKIRT_FLARE_DEG := 7.0

var skeleton: Skeleton3D
var skirt_mesh: MeshInstance3D
var _l_up := -1
var _l_leg := -1
var _r_up := -1
var _r_leg := -1
var _hips := -1


func _init() -> void:
	name = "DemoFigure"
	skeleton = Skeleton3D.new()
	skeleton.name = "Skeleton3D"
	add_child(skeleton)
	_hips = _bone("Hips", -1, Transform3D(Basis(), Vector3(0, HIP_HEIGHT, 0)))
	var spine := _bone("Spine", _hips, Transform3D(Basis(), Vector3(0, 0.08, 0)))
	_bone("Head", spine, Transform3D(Basis(), Vector3(0, 0.6, 0)))
	var down := Basis(Vector3(0, 0, 1), PI)   # +Y of the leg bones runs down the leg
	_l_up = _bone("LeftUpLeg", _hips, Transform3D(down, Vector3(HIP_HALF_WIDTH, -0.05, 0)))
	_l_leg = _bone("LeftLeg", _l_up, Transform3D(Basis(), Vector3(0, THIGH_LEN, 0)))
	_bone("LeftFoot", _l_leg, Transform3D(Basis(), Vector3(0, SHIN_LEN, 0)))
	_r_up = _bone("RightUpLeg", _hips, Transform3D(down, Vector3(-HIP_HALF_WIDTH, -0.05, 0)))
	_r_leg = _bone("RightLeg", _r_up, Transform3D(Basis(), Vector3(0, THIGH_LEN, 0)))
	_bone("RightFoot", _r_leg, Transform3D(Basis(), Vector3(0, SHIN_LEN, 0)))
	var a := deg_to_rad(SKIRT_FLARE_DEG)
	for c in SKIRT_COLUMNS:
		var th := TAU * c / SKIRT_COLUMNS
		var radial := Vector3(sin(th), 0, cos(th))
		var dir := (radial * sin(a) + Vector3.DOWN * cos(a)).normalized()
		var x := Vector3(cos(th), 0, -sin(th))
		var b := Basis(x, dir, x.cross(dir))
		var parent := _bone("skirt_c%02d_1" % c, _hips, Transform3D(b, radial * SKIRT_TOP_RADIUS + Vector3(0, -SKIRT_TOP_DROP, 0)))
		for k in range(2, SKIRT_BONES + 1):
			parent = _bone("skirt_c%02d_%d" % [c, k], parent, Transform3D(Basis(), Vector3(0, SKIRT_BONE_LEN, 0)))
	skeleton.reset_bone_poses()
	_add_body_meshes()
	_add_skirt_mesh()


## Leg swing for a gait: [param p] = gait phase (rad), [param amp] = thigh swing (rad),
## [param knee] = largest knee bend (rad), [param hip_yaw] = pelvis twist (rad).
func set_gait(p: float, amp: float, knee: float, hip_yaw := 0.0) -> void:
	var down := Basis(Vector3(0, 0, 1), PI)
	skeleton.set_bone_pose_rotation(_hips, Quaternion(Vector3.UP, hip_yaw * sin(p)))
	for side in 2:
		var q := p + (0.0 if side == 0 else PI)
		var phi := amp * sin(q)
		var kappa := knee * maxf(0.0, cos(q))
		var up := _l_up if side == 0 else _r_up
		var leg := _l_leg if side == 0 else _r_leg
		skeleton.set_bone_pose_rotation(up, (Basis(Vector3.RIGHT, -phi) * down).get_rotation_quaternion())
		skeleton.set_bone_pose_rotation(leg, Quaternion(Vector3.RIGHT, -kappa))


## The real leg volumes (for [ClothProbe]): thigh and shin capsules at their full radius.
static func leg_volumes() -> Array[SpringColliderDef]:
	var out: Array[SpringColliderDef] = []
	for side in ["Left", "Right"]:
		out.append(_capsule(side + "UpLeg", THIGH_RADIUS, THIGH_LEN))
		out.append(_capsule(side + "Leg", SHIN_RADIUS, SHIN_LEN))
	return out


static func _capsule(bone: String, r: float, length: float) -> SpringColliderDef:
	var c := SpringColliderDef.new()
	c.name = bone
	c.bone = bone
	c.shape = SpringColliderDef.Shape.CAPSULE
	c.radius = r
	c.height = length + 2.0 * r
	c.offset = Vector3(0, length * 0.5, 0)
	return c


func _bone(bone_name: String, parent: int, rest: Transform3D) -> int:
	var i := skeleton.get_bone_count()
	skeleton.add_bone(bone_name)
	if parent >= 0:
		skeleton.set_bone_parent(i, parent)
	skeleton.set_bone_rest(i, rest)
	return i


func _add_body_meshes() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.57, 0.6)
	mat.roughness = 0.6
	var parts := [["LeftUpLeg", THIGH_RADIUS, THIGH_LEN], ["LeftLeg", SHIN_RADIUS, SHIN_LEN],
		["RightUpLeg", THIGH_RADIUS, THIGH_LEN], ["RightLeg", SHIN_RADIUS, SHIN_LEN],
		["Spine", 0.13, 0.5]]
	for p in parts:
		var att := BoneAttachment3D.new()
		att.name = "Att_" + str(p[0])
		att.bone_name = p[0]
		skeleton.add_child(att)
		var mi := MeshInstance3D.new()
		var cm := CapsuleMesh.new()
		cm.radius = p[1]
		cm.height = float(p[2]) + 2.0 * float(p[1])
		mi.mesh = cm
		mi.position = Vector3(0, float(p[2]) * 0.5, 0)
		mi.material_override = mat
		att.add_child(mi)
	var head := BoneAttachment3D.new()
	head.name = "Att_Head"
	head.bone_name = "Head"
	skeleton.add_child(head)
	var hm := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.11
	sm.height = 0.24
	hm.mesh = sm
	hm.position = Vector3(0, 0.12, 0)
	hm.material_override = mat
	head.add_child(hm)


## A cone-shaped cloth over the skirt chains: one ring of vertices per joint plus the tips,
## 4 columns of vertices between neighbouring chains, weights shared linearly between the two chains.
func _add_skirt_mesh() -> void:
	var sub := 4
	var rings := SKIRT_BONES + 1
	var around := SKIRT_COLUMNS * sub
	var verts := PackedVector3Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var uvs := PackedVector2Array()
	for r in rings:
		for u in around + 1:
			var c0 := (u / sub) % SKIRT_COLUMNS
			var c1 := (c0 + 1) % SKIRT_COLUMNS
			var f := float(u % sub) / sub
			if u == around:
				c0 = 0
				c1 = 1
				f = 0.0
			var p0 := _ring_point(c0, r)
			var p1 := _ring_point(c1, r)
			verts.append(p0.lerp(p1, f))
			var k := mini(r, SKIRT_BONES - 1) + 1
			bones.append_array([skeleton.find_bone("skirt_c%02d_%d" % [c0, k]), skeleton.find_bone("skirt_c%02d_%d" % [c1, k]), 0, 0])
			weights.append_array([1.0 - f, f, 0.0, 0.0])
			uvs.append(Vector2(float(u) / around, float(r) / (rings - 1)))
	var idx := PackedInt32Array()
	for r in rings - 1:
		for u in around:
			var a := r * (around + 1) + u
			var b := a + around + 1
			idx.append_array([a, a + 1, b, a + 1, b + 1, b])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_BONES] = bones
	arr[Mesh.ARRAY_WEIGHTS] = weights
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.3, 0.62)
	mat.roughness = 0.75
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	var skin := Skin.new()
	for b in skeleton.get_bone_count():
		skin.add_bind(b, skeleton.get_bone_global_rest(b).affine_inverse())
	skirt_mesh = MeshInstance3D.new()
	skirt_mesh.name = "SkirtMesh"
	skirt_mesh.mesh = mesh
	skirt_mesh.skin = skin
	skeleton.add_child(skirt_mesh)
	skirt_mesh.skeleton = NodePath("..")


func _ring_point(c: int, r: int) -> Vector3:
	var k := mini(r, SKIRT_BONES - 1) + 1
	var g := skeleton.get_bone_global_rest(skeleton.find_bone("skirt_c%02d_%d" % [c, k]))
	return g.origin + (g.basis.y * SKIRT_BONE_LEN if r == SKIRT_BONES else Vector3.ZERO)
