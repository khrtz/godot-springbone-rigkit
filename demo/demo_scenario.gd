extends RefCounted
## Builds one run of the demo (figure + SpringRig + InertiaFeeder + ClothProbe + course) under a
## parent node and plays it through the engine loop. Shared by the tests (tests/run_tests.gd) and the
## measuring tool (tools/measure.gd).
##
## Options (all optional):
##   colliders: bool = true         use the leg colliders of the config
##   inertia: float = -1            inertia gain of the skirt (-1 = the config's)
##   center: String = ""            "world" / "node" (= the config's)
##   reset_on_teleport: bool = true
##   physics: bool = false          skeleton modifiers and the course in physics frames
##   scale: float = 1.0             build the figure this much larger ...
##   bake: bool = true              ... and bake that scale with ScaleBaker (false = leave it on the node)
##   rows: Array = []               per-joint rows for the skirt (see SpringChainGroup.rows)
##   no_springs: bool = false       no SpringRig at all (the skirt follows the hips rigidly)

const Figure := preload("res://demo/demo_figure.gd")
const Course := preload("res://demo/demo_course.gd")
const CONFIG := "res://demo/skirt_rig.json"

var parent: Node
var figure: Node3D
var rig: SpringRig
var feeder: InertiaFeeder
var probe: ClothProbe
var course: Node
var opts := {}
var scale := 1.0


func build(p_parent: Node, p_opts := {}) -> void:
	parent = p_parent
	opts = p_opts
	scale = float(opts.get("scale", 1.0))
	figure = Figure.new()
	parent.add_child(figure)
	var ls := 1.0
	if not is_equal_approx(scale, 1.0):
		figure.scale = Vector3.ONE * scale
		if bool(opts.get("bake", true)):
			ls = ScaleBaker.bake_node_scale(figure)
	var cfg := SpringRigConfig.from_json_file(CONFIG)
	var g := cfg.get_group("skirt")
	if not bool(opts.get("colliders", true)):
		g.use_all_colliders = false
		g.collider_names = PackedStringArray(["floor"])
	if float(opts.get("inertia", -1.0)) >= 0.0:
		g.inertia_gain = float(opts["inertia"])
	match str(opts.get("center", "")):
		"world":
			g.center = SpringChainGroup.Center.WORLD
		"node":
			g.center = SpringChainGroup.Center.NODE
	if opts.has("rows"):
		var rs: Array[Dictionary] = []
		for r in opts["rows"]:
			rs.append(r)
		g.rows = rs
	probe = ClothProbe.new()
	probe.skeleton = figure.skeleton
	probe.root = figure
	probe.flare_bone = "Hips"
	probe.reference_volumes = Figure.leg_volumes()
	probe.length_scale = ls
	probe.surface_samples = 3
	if not bool(opts.get("no_springs", false)):
		rig = SpringRig.new()
		rig.build_on_ready = false
		rig.skeleton = figure.skeleton
		rig.config = cfg
		rig.length_scale = ls
		rig.inertia_target = figure
		figure.add_child(rig)
		rig.build()
		feeder = rig.feeder
		if feeder == null:   # inertia 0: keep a feeder for the teleport reset
			feeder = InertiaFeeder.new()
			rig.add_child(feeder)
		feeder.reset_on_teleport = bool(opts.get("reset_on_teleport", true))
		probe.simulators = rig.get_simulators()
	figure.add_child(probe)
	course = Course.new()
	parent.add_child(course)
	course.setup(figure, feeder, probe, bool(opts.get("physics", false)))
	if rig != null:
		probe.attach()
	else:
		# no simulators: sample on the skeleton's own update, reading the skirt bones as chains
		_rigid_chains()
		figure.skeleton.skeleton_updated.connect(probe.sample)


## Plays the course to its end (or [param seconds]) through the engine loop. Returns the probe report.
func run(seconds := -1.0) -> Dictionary:
	var tree := parent.get_tree()
	var phys := bool(opts.get("physics", false))
	while not course.done and (seconds < 0.0 or course.t < seconds):
		if phys:
			await tree.physics_frame
		else:
			await tree.process_frame
	return probe.report()


func free_all() -> void:
	if probe != null:
		probe.detach()
	if course != null:
		course.queue_free()
	if figure != null:
		figure.queue_free()


## For no_springs: measure the skirt bones as they hang from the hips, through a dummy simulator that
## is never processed (it only names the chains for the probe).
func _rigid_chains() -> void:
	var sim := SpringBoneSimulator3D.new()
	sim.active = false
	var sk: Skeleton3D = figure.skeleton
	sk.add_child(sim)
	sim.setting_count = Figure.SKIRT_COLUMNS
	for c in Figure.SKIRT_COLUMNS:
		sim.set_root_bone_name(c, "skirt_c%02d_1" % c)
		sim.set_end_bone_name(c, "skirt_c%02d_%d" % [c, Figure.SKIRT_BONES])
		sim.set_extend_end_bone(c, true)
		sim.set_end_bone_length(c, Figure.SKIRT_BONE_LEN * probe.length_scale)
	var arr: Array[SpringBoneSimulator3D] = [sim]
	probe.simulators = arr
