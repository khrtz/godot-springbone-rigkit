extends SceneTree
## Plays the demo course once, headless, and prints the ClothProbe report as JSON (one line, prefixed
## "REPORT "). Optionally writes the per-frame samples as CSV.
##
##   godot --headless --fixed-fps 30 --path . -s tools/measure.gd -- [options]
##
## Options: --no-colliders, --no-springs, --inertia <gain>, --center world|node, --no-reset,
##          --physics, --scale <s>, --no-bake, --csv <path>,
##          --points <path> --at <t1,t2,...>  (chain points and leg axes at those times, JSON)

const Scenario := preload("res://demo/demo_scenario.gd")


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	var a := OS.get_cmdline_user_args()
	var opts := {}
	var csv := ""
	var points := ""
	var want_t: Array = []
	var i := 0
	while i < a.size():
		match a[i]:
			"--no-colliders":
				opts["colliders"] = false
			"--no-springs":
				opts["no_springs"] = true
			"--inertia":
				i += 1
				opts["inertia"] = float(a[i])
			"--center":
				i += 1
				opts["center"] = a[i]
			"--no-reset":
				opts["reset_on_teleport"] = false
			"--physics":
				opts["physics"] = true
			"--scale":
				i += 1
				opts["scale"] = float(a[i])
			"--no-bake":
				opts["bake"] = false
			"--csv":
				i += 1
				csv = a[i]
			"--points":
				i += 1
				points = a[i]
			"--at":
				i += 1
				for x in a[i].split(","):
					want_t.append(float(x))
		i += 1
	var sc := Scenario.new()
	sc.build(root, opts)
	var snaps := {}
	if points != "":
		# right after the probe's sample of the first frame at or past each requested time (the times
		# of the CSV's "t" column)
		var cb := func():
			if sc.probe.samples.is_empty():
				return
			var t: float = sc.probe.samples[-1]["t"]
			for wt in want_t:
				var key := "%.3f" % wt
				if not snaps.has(key) and t >= wt - 1e-4:
					snaps[key] = _snapshot(sc)
		if sc.rig != null:
			sc.rig.get_simulators()[-1].modification_processed.connect(cb)
		else:
			sc.figure.skeleton.skeleton_updated.connect(cb)
	var rep: Dictionary = await sc.run()
	print("REPORT ", JSON.stringify(rep))
	if csv != "":
		sc.probe.save_csv(csv)
	if points != "":
		var f := FileAccess.open(points, FileAccess.WRITE)
		f.store_string(JSON.stringify(snaps))
	quit()


## Chain points and leg axes in the figure's own frame (x right, y up, z forward) for drawing.
func _snapshot(sc) -> Dictionary:
	var inv: Transform3D = sc.figure.global_transform.affine_inverse()
	var chains := []
	for pts in sc.probe.get_chain_points():
		var c := []
		for p in pts:
			var q: Vector3 = inv * p
			c.append([q.x, q.y, q.z])
		chains.append(c)
	var legs := []
	var sk: Skeleton3D = sc.figure.skeleton
	for v in sc.probe.reference_volumes:
		var g: Transform3D = sk.global_transform * sk.get_bone_global_pose(sk.find_bone(v.bone))
		var half: float = v.height * 0.5 - v.radius
		var c0: Vector3 = inv * (g * (v.offset - Vector3(0, half, 0)))
		var c1: Vector3 = inv * (g * (v.offset + Vector3(0, half, 0)))
		legs.append({"a": [c0.x, c0.y, c0.z], "b": [c1.x, c1.y, c1.z], "r": v.radius})
	return {"chains": chains, "legs": legs, "t": sc.course.t}
