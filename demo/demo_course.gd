extends Node
## Drives the demo figure along a fixed course, frame by frame, and labels each part of it for
## [ClothProbe]. The course is the one the kit's tests and README numbers use (seconds):
##   0.0-1.5   idle
##   1.5-4.5   walk +Z at 1.2 m/s
##   4.5-4.65  turn 180 degrees in 0.15 s (half speed)
##   4.65-6.0  walk -Z
##   6.0-7.5   run -Z at 3.0 m/s
##   7.5-9.0   dead stop, idle
##   9.0       teleport 5 m along +X
##   9.0-10.5  idle
## Runs before the skeleton's modifiers (process_priority -100). With [member physics] it steps in
## _physics_process and puts the skeleton's modifiers in physics frames too.

signal finished

const WALK_SPEED := 1.2      # m/s
const RUN_SPEED := 3.0       # m/s
const WALK_CADENCE := 0.93   # gait cycles per second (about 112 steps per minute)
const RUN_CADENCE := 1.4
const WALK_SWING := 25.0     # thigh swing, degrees each way
const RUN_SWING := 40.0
const WALK_KNEE := 35.0      # largest knee bend, degrees
const RUN_KNEE := 75.0
const HIP_YAW := 4.0         # pelvis twist, degrees each way
const LENGTH := 10.5

var figure: Node3D                # demo_figure.gd
var feeder: InertiaFeeder         # optional
var probe: ClothProbe             # optional
var physics := false
var auto_run := true              # step from the engine loop; off = call step() yourself
var t := 0.0
var done := false
var pos := Vector3.ZERO
var yaw := 0.0
var _amp := 0.0
var _knee := 0.0
var _phase := 0.0
var _first := true


func _init() -> void:
	process_priority = -100
	process_physics_priority = -100


func setup(p_figure: Node3D, p_feeder: InertiaFeeder = null, p_probe: ClothProbe = null, p_physics := false) -> void:
	figure = p_figure
	feeder = p_feeder
	probe = p_probe
	physics = p_physics
	var sk: Skeleton3D = figure.skeleton
	sk.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS if physics else Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_IDLE
	if probe != null:
		probe.physics = physics
		probe.phase = "idle"
	if feeder != null:
		feeder.auto_update = false


func restart() -> void:
	t = 0.0
	done = false
	pos = Vector3.ZERO
	yaw = 0.0
	_first = true


func _process(dt: float) -> void:
	if auto_run and not physics and figure != null:
		step(dt)


func _physics_process(dt: float) -> void:
	if auto_run and physics and figure != null:
		step(dt)


## One frame of the course.
func step(dt: float) -> void:
	if done:
		return
	var v := 0.0
	var gait := "idle"
	var ph := "idle"
	if t >= 1.5 and t < 4.5:
		v = WALK_SPEED; gait = "walk"; ph = "walk"
	elif t >= 4.5 and t < 4.65:
		v = WALK_SPEED * 0.5; gait = "walk"; ph = "turn"
		yaw = lerpf(0.0, PI, (t - 4.5) / 0.15)
	elif t >= 4.65 and t < 6.0:
		v = WALK_SPEED; gait = "walk"; ph = "walk_back"; yaw = PI
	elif t >= 6.0 and t < 7.5:
		v = RUN_SPEED; gait = "run"; ph = "run"; yaw = PI
	elif t >= 7.5 and t < 9.0:
		ph = "stop"
	elif t >= 9.0:
		ph = "after_teleport"
	if t >= 9.0 and t - dt < 9.0:
		pos += Vector3(5, 0, 0)
	pos += Vector3(sin(yaw), 0, cos(yaw)) * v * dt
	figure.position = pos
	figure.rotation.y = yaw
	# the gait eases in and out over ~0.1 s, as a cross-fade between clips would
	var want_amp := 0.0
	var want_knee := 0.0
	var cad := WALK_CADENCE
	if gait == "walk":
		want_amp = deg_to_rad(WALK_SWING); want_knee = deg_to_rad(WALK_KNEE)
	elif gait == "run":
		want_amp = deg_to_rad(RUN_SWING); want_knee = deg_to_rad(RUN_KNEE); cad = RUN_CADENCE
	var k := 1.0 - exp(-dt / 0.1)
	_amp = lerpf(_amp, want_amp, k)
	_knee = lerpf(_knee, want_knee, k)
	_phase += TAU * cad * dt
	figure.set_gait(_phase, _amp, _knee, deg_to_rad(HIP_YAW) * (_amp / deg_to_rad(WALK_SWING)))
	if feeder != null:
		feeder.step(figure.global_position if figure.is_inside_tree() else pos, dt, _first)
	if probe != null:
		probe.phase = ph
		probe.frame_dt = dt
	_first = false
	t += dt
	if t > LENGTH:
		done = true
		finished.emit()
