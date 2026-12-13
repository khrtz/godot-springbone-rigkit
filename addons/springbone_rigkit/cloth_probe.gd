class_name ClothProbe
extends Node
## Measures spring chains every frame, right after the last simulator ran, so a headless run
## (no GPU, [code]--headless --fixed-fps 30[/code]) can check a rig by numbers:
## [br]- penetration: how deep chain joints and tips sit inside reference volumes (the real legs,
##   not the tuned colliders), and how many at once;
## [br]- tip speed: tip velocity in the root's frame, i.e. with the root's travel and turning taken
##   out (swing, jitter, settling);
## [br]- flare: the largest horizontal distance of a tip from a reference bone (a skirt opening up);
## [br]- surface penetration (optional, [member surface_samples]): points on straight lines between
##   neighbouring chains, row by row, which stand in for the cloth between chains. The engine's
##   colliders act on chain joints only, so this is where a rig still cuts into a leg.
##
## Results are kept per [member phase] (set it from the script that drives the figure) and per frame.
## [codeblock]
## probe.skeleton = skeleton
## probe.root = figure
## probe.simulators = rig.get_simulators()
## probe.reference_volumes = [leg_l, leg_r]   # SpringColliderDef, capsules or spheres
## probe.flare_bone = "Hips"
## probe.attach()                             # sample after the last simulator, every frame
## ...
## print(probe.report())
## [/codeblock]

@export var skeleton: Skeleton3D
## The figure's root: tip speeds are measured in its frame (its travel and turning taken out).
@export var root: Node3D
## Chains to measure (all settings of each simulator).
var simulators: Array[SpringBoneSimulator3D] = []
## Volumes to test penetration against (capsules and spheres on bones; planes are ignored).
var reference_volumes: Array[SpringColliderDef] = []
## Multiplies the lengths of [member reference_volumes].
@export var length_scale := 1.0
## Bone the flare is measured from (horizontal distance). Empty = no flare.
@export var flare_bone := ""
## Label of the current part of the run; results are grouped by it.
@export var phase := "default"
## Frame time used for speeds. 0 = the node's process delta (physics delta with [member physics]).
@export var frame_dt := 0.0
## The skeleton runs its modifiers in physics frames.
@export var physics := false
## A root jump larger than this in one sample is not counted as tip speed.
@export var teleport_distance := 2.0
## Points tested between each pair of neighbouring chains at each row (0 = off). Neighbours are
## consecutive settings of a simulator.
@export var surface_samples := 0
## The last chain of a simulator neighbours the first (a closed skirt).
@export var surface_closed := true
## Keep every sample (for CSV export).
@export var keep_samples := true

var time := 0.0
var samples: Array[Dictionary] = []
var phases := {}
## Largest tip jump in the root's frame on a frame where the root jumped (m).
var teleport_tip_jump := 0.0
var _prev_tips := PackedVector3Array()
var _prev_root := Vector3.INF
var _attached: SpringBoneSimulator3D


## Samples after [param sim] (default: the last of [member simulators]) runs, every frame.
func attach(sim: SpringBoneSimulator3D = null) -> void:
	detach()
	if sim == null and not simulators.is_empty():
		sim = simulators[-1]
	if sim == null:
		push_error("ClothProbe: nothing to attach to")
		return
	_attached = sim
	sim.modification_processed.connect(_on_processed)


func detach() -> void:
	if _attached != null and is_instance_valid(_attached) and _attached.modification_processed.is_connected(_on_processed):
		_attached.modification_processed.disconnect(_on_processed)
	_attached = null


func clear() -> void:
	time = 0.0
	samples.clear()
	phases.clear()
	teleport_tip_jump = 0.0
	_prev_tips = PackedVector3Array()
	_prev_root = Vector3.INF


## World positions of every chain of [member simulators]: joints from the root down, then the tip
## (the end bone's head + end length along its +Y).
func get_chain_points() -> Array[PackedVector3Array]:
	var out: Array[PackedVector3Array] = []
	var xf := skeleton.global_transform
	for sim in simulators:
		for i in sim.setting_count:
			var bones := _chain_bones(sim.get_root_bone(i), sim.get_end_bone(i))
			var pts := PackedVector3Array()
			for b in bones:
				pts.append(xf * skeleton.get_bone_global_pose(b).origin)
			if not bones.is_empty():
				var e := xf * skeleton.get_bone_global_pose(bones[-1])
				pts.append(e.origin + e.basis.y.normalized() * sim.get_end_bone_length(i) * _xf_scale())
			out.append(pts)
	return out


## Penetration depth of a world point in the reference volumes (m, <= 0 = outside all).
func depth_at(p: Vector3) -> float:
	var best := -INF
	var xf := skeleton.global_transform
	var gs := _xf_scale()
	for v in reference_volumes:
		if v.shape == SpringColliderDef.Shape.PLANE:
			continue
		var bi := skeleton.find_bone(v.bone)
		if bi < 0:
			continue
		var g := xf * skeleton.get_bone_global_pose(bi)
		var r := v.radius * length_scale * gs
		var c := g * (v.offset * length_scale)
		var d: float
		if v.shape == SpringColliderDef.Shape.SPHERE:
			d = r - p.distance_to(c)
		else:
			var rot := Basis(Quaternion.from_euler(v.rotation_degrees * (PI / 180.0)))
			var ax := (g.basis * rot.y).normalized()
			var half := maxf(0.0, v.height * length_scale * gs * 0.5 - r)
			var a0 := c - ax * half
			var q := a0 + ax * clampf((p - a0).dot(ax), 0.0, 2.0 * half)
			d = r - p.distance_to(q)
		best = maxf(best, d)
	return best


## Takes one sample now (called by [method attach]'s hook; call it yourself in manual setups).
func sample(dt := -1.0) -> void:
	if skeleton == null:
		return
	if dt < 0.0:
		dt = frame_dt if frame_dt > 0.0 else (get_physics_process_delta_time() if physics else get_process_delta_time())
	var chains := get_chain_points()
	var pen_n := 0
	var pen_max := 0.0
	var tips := PackedVector3Array()
	var flare := 0.0
	var fb := skeleton.find_bone(flare_bone) if flare_bone != "" else -1
	var fp := skeleton.global_transform * skeleton.get_bone_global_pose(fb).origin if fb >= 0 else Vector3.ZERO
	var surf_n := 0
	var surf_max := 0.0
	if surface_samples > 0:
		var base := 0
		for sim in simulators:
			var n := sim.setting_count
			for i in n:
				if i == n - 1 and not surface_closed:
					break
				var a: PackedVector3Array = chains[base + i]
				var b: PackedVector3Array = chains[base + (i + 1) % n]
				for j in range(1, mini(a.size(), b.size())):
					for k in surface_samples:
						var d := depth_at(a[j].lerp(b[j], float(k + 1) / (surface_samples + 1)))
						if d > 0.0:
							surf_n += 1
							surf_max = maxf(surf_max, d)
			base += n
	for pts in chains:
		for j in range(1, pts.size()):
			var d := depth_at(pts[j])
			if d > 0.0:
				pen_n += 1
				pen_max = maxf(pen_max, d)
		var tip: Vector3 = pts[-1]
		tips.append(tip)
		if fb >= 0:
			flare = maxf(flare, Vector2(tip.x - fp.x, tip.z - fp.z).length())
	var rx := root.global_transform.orthonormalized() if root != null else Transform3D.IDENTITY
	var inv := rx.affine_inverse()
	var local_tips := PackedVector3Array()
	for p in tips:
		local_tips.append(inv * p)
	var jumped := _prev_root != Vector3.INF and rx.origin.distance_to(_prev_root) > teleport_distance
	var tip_v := 0.0
	if _prev_tips.size() == local_tips.size() and dt > 0.0:
		for i in local_tips.size():
			var dv := local_tips[i] - _prev_tips[i]
			if jumped:
				teleport_tip_jump = maxf(teleport_tip_jump, dv.length())
			else:
				tip_v = maxf(tip_v, dv.length() / dt)
	_prev_tips = local_tips
	_prev_root = rx.origin
	if not phases.has(phase):
		phases[phase] = {"frames": 0, "pen_frames": 0, "pen_points_max": 0, "pen_depth_max": 0.0,
			"tip_speed_max": 0.0, "tip_speed_sum": 0.0, "flare_max": 0.0, "start": time,
			"surface_pen_points_max": 0, "surface_pen_depth_max": 0.0}
	var P: Dictionary = phases[phase]
	P["frames"] += 1
	if pen_n > 0:
		P["pen_frames"] += 1
	P["pen_points_max"] = maxi(P["pen_points_max"], pen_n)
	P["pen_depth_max"] = maxf(P["pen_depth_max"], pen_max)
	P["tip_speed_max"] = maxf(P["tip_speed_max"], tip_v)
	P["tip_speed_sum"] += tip_v
	P["flare_max"] = maxf(P["flare_max"], flare)
	P["surface_pen_points_max"] = maxi(P["surface_pen_points_max"], surf_n)
	P["surface_pen_depth_max"] = maxf(P["surface_pen_depth_max"], surf_max)
	if keep_samples:
		samples.append({"t": time, "phase": phase, "pen_points": pen_n, "pen_depth": pen_max,
			"tip_speed": tip_v, "flare": flare, "surface_pen_points": surf_n, "surface_pen_depth": surf_max})
	time += dt


## Per phase: frames, pen_frames, pen_points_max, pen_depth_max (m), tip_speed_max (m/s),
## tip_speed_mean (m/s), flare_max (m), surface_pen_points_max, surface_pen_depth_max (m), start (s).
## Plus "teleport_tip_jump" (m).
func report() -> Dictionary:
	var out := {}
	for k in phases.keys():
		var P: Dictionary = phases[k].duplicate()
		P["tip_speed_mean"] = P["tip_speed_sum"] / maxf(1.0, P["frames"])
		P.erase("tip_speed_sum")
		out[k] = P
	out["teleport_tip_jump"] = teleport_tip_jump
	return out


## Largest value of [param key] over all phases (or over the phases listed).
func max_of(key: String, only: PackedStringArray = PackedStringArray()) -> float:
	var m := 0.0
	for k in phases.keys():
		if only.is_empty() or only.has(k):
			m = maxf(m, float(phases[k][key]))
	return m


## Writes the kept samples as CSV (t, phase, pen_points, pen_depth, tip_speed, flare,
## surface_pen_points, surface_pen_depth).
func save_csv(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_line("t,phase,pen_points,pen_depth,tip_speed,flare,surface_pen_points,surface_pen_depth")
	for s in samples:
		f.store_line("%.4f,%s,%d,%.5f,%.5f,%.5f,%d,%.5f" % [s["t"], s["phase"], s["pen_points"], s["pen_depth"],
			s["tip_speed"], s["flare"], s["surface_pen_points"], s["surface_pen_depth"]])
	return OK


func _on_processed() -> void:
	sample()


func _chain_bones(root_bone: int, end_bone: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var b := end_bone
	while b >= 0:
		out.append(b)
		if b == root_bone:
			break
		b = skeleton.get_bone_parent(b)
	out.reverse()
	return out


func _xf_scale() -> float:
	return skeleton.global_transform.basis.get_scale().x
