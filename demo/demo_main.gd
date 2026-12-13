extends Node3D
## The demo scene: the procedural figure walks the test course in a loop with its skirt built from
## demo/skirt_rig.json. Open the project in the editor and run it (F5). Space toggles the leg
## colliders, so the skirt can be compared with and without them.

const Figure := preload("res://demo/demo_figure.gd")
const Course := preload("res://demo/demo_course.gd")

var figure: Node3D
var rig: SpringRig
var course: Node
var cam: Camera3D
var label: Label
var colliders_on := true


func _ready() -> void:
	_stage()
	figure = Figure.new()
	add_child(figure)
	rig = SpringRig.new()
	rig.build_on_ready = false
	rig.skeleton = figure.skeleton
	rig.config_file = "res://demo/skirt_rig.json"
	rig.inertia_target = figure
	figure.add_child(rig)
	rig.build()
	course = Course.new()
	add_child(course)
	course.setup(figure, rig.feeder)
	course.finished.connect(_on_finished)
	_update_label()


func _process(dt: float) -> void:
	var look: Vector3 = figure.position + Vector3(0, 0.7, 0)
	var want := look + Vector3(2.2, 0.5, 2.6)
	cam.position = cam.position.lerp(want, 1.0 - exp(-dt / 0.3)) if cam.position != Vector3.ZERO else want
	cam.look_at(look, Vector3.UP)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_SPACE:
		colliders_on = not colliders_on
		var sim := rig.get_simulator("skirt")
		_toggle_colliders(sim)
		_update_label()


## Off = every leg collider goes on each chain's exclude list (the floor stays).
func _toggle_colliders(sim: SpringBoneSimulator3D) -> void:
	for i in sim.setting_count:
		sim.set_enable_all_child_collisions(i, true)
		sim.set_exclude_collision_count(i, 0)
		if not colliders_on:
			var n := 0
			for c in sim.get_children():
				if c is SpringBoneCollision3D and not c is SpringBoneCollisionPlane3D:
					n += 1
			sim.set_exclude_collision_count(i, n)
			var k := 0
			for c in sim.get_children():
				if c is SpringBoneCollision3D and not c is SpringBoneCollisionPlane3D:
					sim.set_exclude_collision_path(i, k, sim.get_path_to(c))
					k += 1


func _on_finished() -> void:
	course.restart()   # jumps back to the start: the feeder sees the jump and resets the chains


func _update_label() -> void:
	label.text = "Space: leg colliders %s" % ("on" if colliders_on else "off")


func _stage() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.93, 0.93, 0.94)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(1, 1, 1)
	e.ambient_light_energy = 0.5
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var fl := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 40)
	fl.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.8, 0.8, 0.82)
	fl.material_override = fm
	add_child(fl)
	cam = Camera3D.new()
	cam.fov = 40.0
	add_child(cam)
	cam.current = true
	var ui := CanvasLayer.new()
	label = Label.new()
	label.position = Vector2(16, 12)
	label.add_theme_color_override("font_color", Color(0.1, 0.1, 0.1))
	ui.add_child(label)
	add_child(ui)
