extends SceneTree
## Headless tests of the addon on the demo figure. Run from the repository root:
##
##   godot --headless --path . --import
##   godot --headless --fixed-fps 30 --path . -s tests/run_tests.gd
##
## Exit code 0 when every test passes. Each test prints "PASS name" or "FAIL name: reason".
## The frame-rate test starts two more Godot processes (tools/measure.gd at 30 and 60 fps).

const Scenario := preload("res://demo/demo_scenario.gd")
const Figure := preload("res://demo/demo_figure.gd")

# Thresholds on the demo course (see README, "Measured on the demo"). Joint penetration is measured
# against the full leg volumes, which equal the colliders here; the joint radius keeps joints out.
const MAX_JOINT_DEPTH := 0.005        # m, any moving phase, colliders on
const MIN_JOINT_DEPTH_NO_COLLIDERS := 0.03   # m, walk, colliders off (the legs do reach the skirt)
const MAX_WALK_TIP_SPEED := 2.0       # m/s, in the root's frame
const MAX_IDLE_TIP_SPEED_MEAN := 0.05 # m/s
const MAX_FLARE := 0.6                # m
const MAX_TELEPORT_TIP_JUMP := 0.05   # m

var _failed := 0
var _passed := 0


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	print("Godot ", Engine.get_version_info()["string"])
	_test_config_parse()
	await _test_build()
	await _test_rows_applied()
	await _test_walk_with_colliders()
	await _test_walk_without_colliders()
	await _test_reset_on_teleport()
	await _test_inertia_gain()
	await _test_scale_baker()
	_test_frame_rate_physics_step()
	print("%d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func _check(test_name: String, ok: bool, why := "") -> void:
	if ok:
		_passed += 1
		print("PASS ", test_name)
	else:
		_failed += 1
		print("FAIL ", test_name, ": ", why)


func _run(opts: Dictionary) -> Array:
	var sc := Scenario.new()
	sc.build(root, opts)
	var rep: Dictionary = await sc.run()
	sc.free_all()
	await process_frame
	return [rep, sc]


func _test_config_parse() -> void:
	var cfg := SpringRigConfig.from_json_file("res://demo/skirt_rig.json")
	var g := cfg.get_group("skirt") if cfg != null else null
	_check("config_parse", g != null and cfg.colliders.size() == 7
		and is_equal_approx(g.stiffness.x, 2.0) and is_equal_approx(g.stiffness.y, 0.9)
		and is_equal_approx(g.drag, 0.6) and is_equal_approx(g.inertia_gain, 0.05)
		and g.center == SpringChainGroup.Center.NODE and not g.use_all_colliders
		and g.collider_names.size() == 7
		and cfg.get_collider("floor").shape == SpringColliderDef.Shape.PLANE
		and cfg.get_collider("knee_l").shape == SpringColliderDef.Shape.SPHERE,
		"values differ from demo/skirt_rig.json")
	var cfg2 := SpringRigConfig.from_json_string('{"chains": [{"root": "^a$", "center": "Hips", "colliders": [], "axis": "x"}]}')
	var g2 := cfg2.groups[0]
	_check("config_parse_bone_center", g2.center == SpringChainGroup.Center.BONE and g2.center_bone == "Hips"
		and not g2.use_all_colliders and g2.collider_names.is_empty()
		and g2.rotation_axis == SkeletonModifier3D.ROTATION_AXIS_X, "bone centre / empty colliders / axis")


func _test_build() -> void:
	var fig := Figure.new()
	root.add_child(fig)
	var cfg := SpringRigConfig.from_json_file("res://demo/skirt_rig.json")
	cfg.groups[0].overrides = {"^skirt_c00_1$": {"stiffness": [2.4, 1.2]}}
	var rig := SpringRig.new()
	rig.skeleton = fig.skeleton
	rig.config = cfg
	rig.inertia_target = fig
	fig.add_child(rig)   # builds in _ready
	await process_frame
	var sims := rig.get_simulators()
	var sim: SpringBoneSimulator3D = sims[0] if sims.size() == 1 else null
	var ok := sim != null and sim.setting_count == Figure.SKIRT_COLUMNS and sim.get_child_count() == 7
	var why := "simulators %d" % sims.size()
	if ok:
		var i0 := -1
		var i1 := -1
		for i in sim.setting_count:
			if sim.get_root_bone_name(i) == "skirt_c00_1":
				i0 = i
			elif sim.get_root_bone_name(i) == "skirt_c01_1":
				i1 = i
		ok = i0 >= 0 and i1 >= 0 and sim.get_end_bone_name(i0) == "skirt_c00_%d" % Figure.SKIRT_BONES
		ok = ok and is_equal_approx(sim.get_stiffness(i0), 2.4) and is_equal_approx(sim.get_stiffness(i1), 2.0)
		ok = ok and rig.center_node != null and rig.center_node.get_parent() == fig
		ok = ok and rig.feeder != null
		why = "chains, override, centre node or feeder not as configured"
	_check("build_from_json", ok, why)
	fig.queue_free()
	await process_frame


func _test_rows_applied() -> void:
	var rows := [{"stiffness": 4.0, "drag": 0.6, "gravity": 0.05, "radius": 0.0},
		{"stiffness": 3.0, "drag": 0.5, "gravity": 0.1, "radius": 0.02},
		{"stiffness": 1.2, "drag": 0.4, "gravity": 0.8, "radius": 0.04}]
	var sc := Scenario.new()
	sc.build(root, {"rows": rows})
	var seen := [0]
	sc.rig.rows_applied.connect(func(_s): seen[0] += 1)
	var pending_at_start: bool = sc.rig.has_pending_rows()
	await sc.run(0.5)
	var sim: SpringBoneSimulator3D = sc.rig.get_simulators()[0]
	var ok: bool = pending_at_start and not sc.rig.has_pending_rows() and seen[0] == 1 and sim.is_config_individual(0)
	ok = ok and sim.get_joint_count(0) >= 3
	if ok:
		ok = is_equal_approx(sim.get_joint_stiffness(0, 0), 4.0) and is_equal_approx(sim.get_joint_stiffness(0, 1), 3.0)
		ok = ok and is_equal_approx(sim.get_joint_stiffness(0, sim.get_joint_count(0) - 1), 1.2)
		ok = ok and is_equal_approx(sim.get_joint_gravity(0, 2), 0.8)
	_check("rows_applied_on_first_update", ok, "rows not in place after the first update")
	sc.free_all()
	await process_frame


func _test_walk_with_colliders() -> void:
	var r: Array = await _run({})
	var rep: Dictionary = r[0]
	var moving := PackedStringArray(["walk", "turn", "walk_back", "run", "stop"])
	var depth := 0.0
	for ph in moving:
		depth = maxf(depth, rep[ph]["pen_depth_max"])
	var walk_v: float = rep["walk"]["tip_speed_max"]
	var idle_mean: float = rep["idle"]["tip_speed_mean"]
	var flare := 0.0
	for ph in rep.keys():
		if rep[ph] is Dictionary:
			flare = maxf(flare, rep[ph]["flare_max"])
	print("  joint depth max %.4f m, walk tip speed max %.2f m/s, idle tip speed mean %.3f m/s, flare max %.3f m" % [depth, walk_v, idle_mean, flare])
	_check("walk_joint_penetration", depth <= MAX_JOINT_DEPTH, "%.4f m > %.4f" % [depth, MAX_JOINT_DEPTH])
	_check("walk_tip_speed", walk_v <= MAX_WALK_TIP_SPEED and is_finite(walk_v), "%.2f m/s" % walk_v)
	_check("idle_is_still", idle_mean <= MAX_IDLE_TIP_SPEED_MEAN, "%.3f m/s" % idle_mean)
	_check("flare_bounded", flare <= MAX_FLARE and is_finite(flare), "%.3f m" % flare)


func _test_walk_without_colliders() -> void:
	var r: Array = await _run({"colliders": false})
	var d: float = r[0]["walk"]["pen_depth_max"]
	print("  without colliders: walk joint depth max %.4f m" % d)
	_check("colliders_matter", d >= MIN_JOINT_DEPTH_NO_COLLIDERS, "legs never reach the skirt (%.4f m)" % d)


func _test_reset_on_teleport() -> void:
	# a world centre needs the reset: the chains would stay 5 m behind and be pulled across
	var off: Array = await _run({"center": "world", "reset_on_teleport": false})
	var on: Array = await _run({"center": "world", "reset_on_teleport": true})
	var j_off: float = off[0]["teleport_tip_jump"]
	var j_on: float = on[0]["teleport_tip_jump"]
	var v_off: float = off[0]["after_teleport"]["tip_speed_max"]
	var v_on: float = on[0]["after_teleport"]["tip_speed_max"]
	print("  teleport tip jump: no reset %.3f m, reset %.3f m; tip speed after: %.2f / %.2f m/s" % [j_off, j_on, v_off, v_on])
	_check("reset_on_teleport", j_on <= MAX_TELEPORT_TIP_JUMP and j_off > 0.3 and v_on < 1.0 and v_off > 5.0,
		"jump %.3f / %.3f m, speed %.2f / %.2f m/s" % [j_on, j_off, v_on, v_off])


func _test_inertia_gain() -> void:
	var res := []
	for k in [0.0, 0.05, 0.2]:
		var r: Array = await _run({"inertia": k})
		res.append(r[0]["stop"]["flare_max"])
	print("  flare after the stop, inertia 0 / 0.05 / 0.2: %.3f / %.3f / %.3f m" % res)
	_check("inertia_swings_on_stop", res[1] > res[0] + 0.05 and res[2] > res[1], "%s" % str(res))


func _test_scale_baker() -> void:
	var fig := Figure.new()
	root.add_child(fig)
	fig.scale = Vector3.ONE * 1.5
	var hips_before: float = fig.skeleton.get_bone_global_rest(fig.skeleton.find_bone("Hips")).origin.y
	var aabb_before: AABB = fig.skirt_mesh.mesh.get_aabb()
	var leg: MeshInstance3D = fig.skeleton.get_node("Att_LeftUpLeg").get_child(0)
	var leg_before: AABB = leg.mesh.get_aabb()
	var leg_pos_before: Vector3 = leg.position
	var s := ScaleBaker.bake_node_scale(fig)
	var hips_after: float = fig.skeleton.get_bone_global_rest(fig.skeleton.find_bone("Hips")).origin.y
	var aabb_after: AABB = fig.skirt_mesh.mesh.get_aabb()
	var ok := is_equal_approx(s, 1.5) and fig.scale.is_equal_approx(Vector3.ONE)
	ok = ok and is_equal_approx(hips_after, hips_before * 1.5)
	ok = ok and aabb_after.size.is_equal_approx(aabb_before.size * 1.5)
	ok = ok and leg.mesh.get_aabb().size.is_equal_approx(leg_before.size * 1.5) and leg.position.is_equal_approx(leg_pos_before * 1.5)
	_check("scale_baker_moves_scale_into_data", ok, "scale %.3f, hips %.3f -> %.3f" % [s, hips_before, hips_after])
	fig.queue_free()
	await process_frame
	# the baked figure swings like the 1x figure, 1.5x larger
	var one: Array = await _run({})
	var big: Array = await _run({"scale": 1.5})
	var f1: float = one[0]["walk"]["flare_max"]
	var f15: float = big[0]["walk"]["flare_max"]
	print("  walk flare 1x %.3f m, baked 1.5x %.3f m (ratio %.3f)" % [f1, f15, f15 / f1])
	_check("scale_baker_keeps_behaviour", absf(f15 / f1 - 1.5) < 0.1 and big[0]["walk"]["pen_depth_max"] <= MAX_JOINT_DEPTH * 1.5,
		"ratio %.3f" % (f15 / f1))


## Runs tools/measure.gd at 30 and 60 fps, with the modifiers in process frames and in physics frames.
func _test_frame_rate_physics_step() -> void:
	var exe := OS.get_executable_path()
	var proj := ProjectSettings.globalize_path("res://")
	var got := {}
	for mode in ["process", "physics"]:
		for fps in [30, 60]:
			var args := ["--headless", "--fixed-fps", str(fps), "--path", proj, "-s", "res://tools/measure.gd", "--"]
			if mode == "physics":
				args.append("--physics")
			var out := []
			OS.execute(exe, args, out, true)
			var text := "\n".join(out)
			var i := text.find("REPORT ")
			if i < 0:
				_check("frame_rate_physics_step", false, "no report from a %s %d fps run" % [mode, fps])
				return
			var rep: Dictionary = JSON.parse_string(text.substr(i + 7).get_slice("\n", 0))
			got["%s%d" % [mode, fps]] = rep["run"]["tip_speed_max"]
	print("  run tip speed max: process frames 30 / 60 fps %.3f / %.3f m/s, physics frames %.3f / %.3f m/s" % [
		got["process30"], got["process60"], got["physics30"], got["physics60"]])
	_check("frame_rate_physics_step", absf(got["physics30"] - got["physics60"]) < 1e-3,
		"physics 30 / 60 differ: %.4f / %.4f" % [got["physics30"], got["physics60"]])
