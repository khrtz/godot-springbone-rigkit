class_name ScaleBaker
extends RefCounted
## Moves a uniform scale out of the node tree and into the data: bone rests and poses, skin bind poses,
## mesh vertices (blend shapes included), the positions of meshes that are not skinned to the skeleton,
## and the position tracks of animations. Afterwards the Skeleton3D and the nodes above it can stay at
## scale 1, which SpringBoneSimulator3D is documented to need.
##
## [codeblock]
## var model := preload("res://figure.glb").instantiate()
## model.scale = Vector3.ONE * 1.6
## add_child(model)
## var s := ScaleBaker.bake_node_scale(model)   # model.scale is now 1, the figure is still 1.6x
## rig.length_scale = s                         # the spring config stays in model units
## [/codeblock]


## Bakes [param model]'s own uniform scale into everything under it and sets the node's scale to 1.
## Returns the factor that was baked (1.0 when there was nothing to do). Non-uniform scale is refused.
static func bake_node_scale(model: Node3D, anim_player: AnimationPlayer = null) -> float:
	var s3 := model.scale
	if not (is_equal_approx(s3.x, s3.y) and is_equal_approx(s3.x, s3.z)):
		push_error("ScaleBaker: non-uniform scale %s is not supported" % s3)
		return 1.0
	var s := s3.x
	if is_equal_approx(s, 1.0):
		return 1.0
	if anim_player == null:
		for n in model.find_children("*", "AnimationPlayer", true, false):
			anim_player = n
			break
	model.scale = Vector3.ONE
	for sk in model.find_children("*", "Skeleton3D", true, false):
		bake(model, sk as Skeleton3D, s, anim_player)
	return s


## Bakes the factor [param s] into [param skeleton] and the meshes under [param root].
## [param anim_player] (optional): its position tracks are scaled too.
static func bake(root: Node, skeleton: Skeleton3D, s: float, anim_player: AnimationPlayer = null) -> void:
	if is_equal_approx(s, 1.0):
		return
	for b in skeleton.get_bone_count():
		var r := skeleton.get_bone_rest(b)
		r.origin *= s
		skeleton.set_bone_rest(b, r)
		skeleton.set_bone_pose_position(b, skeleton.get_bone_pose_position(b) * s)
	var done_skins := {}
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.skin != null and not done_skins.has(m.skin):
			done_skins[m.skin] = true
			for i in m.skin.get_bind_count():
				var bp := m.skin.get_bind_pose(i)
				bp.origin *= s
				m.skin.set_bind_pose(i, bp)
		if m.get_parent() != skeleton or m.skin == null:
			m.position *= s
		if m.mesh != null:
			m.mesh = scaled_mesh(m.mesh, s)
	if anim_player != null:
		for an_name in anim_player.get_animation_list():
			var an := anim_player.get_animation(an_name)
			for t in an.get_track_count():
				if an.track_get_type(t) == Animation.TYPE_POSITION_3D:
					for k in an.track_get_key_count(t):
						an.track_set_key_value(t, k, an.track_get_key_value(t, k) * s)


## A copy of [param mesh] with its vertices (and blend shape vertices) scaled by [param s]. Materials,
## surface names and the blend shape mode are kept; compression is dropped.
static func scaled_mesh(mesh: Mesh, s: float) -> ArrayMesh:
	var out := ArrayMesh.new()
	var am := mesh as ArrayMesh
	if am != null:
		out.blend_shape_mode = am.blend_shape_mode
		for i in am.get_blend_shape_count():
			out.add_blend_shape(am.get_blend_shape_name(i))
	for i in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(i)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for j in v.size():
			v[j] *= s
		arr[Mesh.ARRAY_VERTEX] = v
		var bs := mesh.surface_get_blend_shape_arrays(i)
		for b in bs:
			var bv: PackedVector3Array = b[Mesh.ARRAY_VERTEX]
			for j in bv.size():
				bv[j] *= s
			b[Mesh.ARRAY_VERTEX] = bv
		var fmt := 0
		if am != null:
			fmt = am.surface_get_format(i) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		var prim := am.surface_get_primitive_type(i) if am != null else Mesh.PRIMITIVE_TRIANGLES   # PrimitiveMesh: triangles
		out.add_surface_from_arrays(prim, arr, bs, {}, fmt)
		out.surface_set_material(i, mesh.surface_get_material(i))
		if am != null:
			out.surface_set_name(i, am.surface_get_name(i))
	return out
