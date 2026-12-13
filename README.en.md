# godot-springbone-rigkit

A Godot 4.7 addon that builds `SpringBoneSimulator3D` chains and colliders for skirts and hair from a JSON config, and adds inertia, an immediate reset and headless measurement.

[日本語](README.md) ・ English

![license MIT](https://img.shields.io/badge/license-MIT-1f5fd6?style=flat-square)
![Godot 4.7](https://img.shields.io/badge/Godot-4.7-478cbf?style=flat-square)
![GDScript](https://img.shields.io/badge/GDScript-addon-8a8f98?style=flat-square)

![The demo figure running. Left, no leg colliders: skirt joints sink into the leg, the ones inside are red. Right, with colliders: the joints are pushed out around the leg](docs/images/hero_3d.png)

![2.5 s from walking to running, without (left) and with (right) leg colliders](docs/images/hero_3d.gif)

<sub>The demo figure (cylinder legs, a skirt of 12 chains x 5 bones) run headless in Godot 4.7 at a fixed 30 fps; joint and leg positions were written out every frame and drawn in Blender (`-b`, EEVEE). Red spheres are joints inside a leg. Drawn in the figure's own frame (travel removed); the torso is only a marker and drawn short. Regenerate with `python scripts/make_render.py`.</sub>

![The graph shows the deepest skirt joint inside a leg over the demo course: 5.4 cm at a walk and 6.4 cm at a run without colliders, 0 cm in every phase with them. The two left panels show the ring of fourth joints from above, with the legs cut at that height](docs/images/hero_penetration.png)

<sub>Numbers from the same runs. The two left panels show the fourth joint of each chain at t = 3.02 s seen from above; open dots are joints inside a leg. Regenerate with `python scripts/make_figures.py`.</sub>

---

## What it solves

`SpringBoneSimulator3D` does the swinging. Putting it on a character still takes the code below, which this addon collects.

| You need | Engine as is | This addon |
| --- | --- | --- |
| Register chains | One root and end bone per chain, by hand | Finds chains by bone-name regexes (`SpringRig`) |
| Colliders | Place capsule / sphere / plane nodes by hand | Builds them on bones from the JSON `colliders` |
| Per-joint values (stiffness, drag, gravity, radius) | The joint list is made on the first update; values set at load time are dropped | Puts `rows` in after the first update, then resets |
| A centre that moves with the figure | Make the node yourself | Makes a `SpringCenter` node that moves and turns with the figure |
| Swing on starts, stops and turns | With a centre that moves with the figure, the chains no longer feel its motion | Feeds the smoothed root acceleration into `external_force` (`InertiaFeeder`) |
| Teleports | `reset()` takes effect one frame late (4.7) | Detects the jump and resets from that frame |
| Scaled skeletons | The class reference warns a scaled skeleton "will likely not behave as expected" | Bakes the scale into meshes and bones (`ScaleBaker`) |
| Checking a rig | Look at it | Counts leg penetration, tip speed and skirt flare headless (`ClothProbe`) |

Neither this addon nor the engine has constraints between neighbouring chains. If you need them, [godot-bone-cloth](https://github.com/pulppixel/godot-bone-cloth) (MIT, a C++ GDExtension port of KawaiiPhysics) has them (see "Limits and known issues").

## Install

Godot 4.7 or later. Copy `addons/springbone_rigkit/` into your project's `addons/`.

```bash
git clone https://github.com/khrtz/godot-springbone-rigkit
cp -r godot-springbone-rigkit/addons/springbone_rigkit <your-project>/addons/
```

No plugin to enable: every script has a `class_name`. Open the project in the editor once, or run `godot --headless --path <your-project> --import`, and `SpringRig` and the others are available by name.

## Minimal example

A skirt on a glb figure. [demo/demo_main.gd](demo/demo_main.gd) does the same on the procedural figure (code of this shape was checked headless on the demo figure scaled 1.6x).

```gdscript
extends Node3D

@onready var figure: Node3D = $Figure   # the glb instance, scaled 1.6x

func _ready() -> void:
	# keep no scale on the skeleton; the baked factor scales the config's lengths
	var s := ScaleBaker.bake_node_scale(figure)
	var rig := SpringRig.new()
	rig.name = "SpringRig"
	rig.skeleton = figure.find_child("Skeleton3D", true, false) as Skeleton3D
	rig.config_file = "res://skirt_rig.json"
	rig.length_scale = s
	rig.inertia_target = figure      # this node's motion drives the inertia
	rig.use_physics_step = true      # swing in physics frames (same at 30 and 60 fps)
	figure.add_child(rig)            # builds in _ready

func on_teleport() -> void:
	$Figure/SpringRig.reset()          # cuts and the like; jumps over 2 m are detected anyway
```

The shape of `skirt_rig.json` (lengths in model units; colliders in the bone frame, +Y along the bone):

```json
{
  "chains": [{
    "name": "skirt",
    "root": "^skirt_c\\d+_1$", "member": "^skirt_c\\d+_\\d+$",
    "stiffness": [2.0, 0.9], "drag": 0.6, "gravity": 0.4, "radius": 0.015, "end_length": 0.1,
    "center": "node", "axis": "all", "inertia": 0.05, "inertia_max": 0.6,
    "colliders": ["thigh_l", "thigh_r", "shin_l", "shin_r", "floor"],
    "overrides": { "^skirt_c00_1$": { "stiffness": [2.4, 1.2] } }
  }],
  "colliders": [
    { "name": "thigh_l", "bone": "LeftUpLeg", "shape": "capsule", "radius": 0.06, "height": 0.45, "offset": [0, 0.22, 0] },
    { "name": "knee_l", "bone": "LeftLeg", "shape": "sphere", "radius": 0.065 },
    { "name": "floor", "shape": "plane", "offset": [0, 0.01, 0] }
  ]
}
```

- A chain starts at a bone matching `root` whose parent does not match `member`, and follows children matching `member` to its end.
- `center`: `"node"` (a node that moves and turns with the figure, default), `"world"`, or a bone name.
- `colliders` missing = all colliders; `[]` = none.
- `rows`: per-joint `{stiffness, drag, gravity, radius, axis}` from the root down; the last row repeats.
- `overrides`: per-chain values keyed by a regex on the chain's root bone (a stiffer slit edge, for example).

In the inspector, fill a `SpringRigConfig` (Resource) with `SpringChainGroup` and `SpringColliderDef` entries and set it as `SpringRig.config`.

## API

| Class | Main members |
| --- | --- |
| `SpringRig` (Node) | `skeleton`, `config` / `config_file`, `length_scale`, `center_node`, `inertia_target`, `use_physics_step`, `build()`, `clear()`, `reset()`, `get_simulators()`, `get_simulator(name)`, `has_pending_rows()`, `static find_chains(sk, group)`, `static reset_simulator(sim)`, signals `built`, `rows_applied` |
| `SpringRigConfig` (Resource) | `groups`, `colliders`, `static from_json_file / from_json_string / from_dict`, `static apply_dict(group, dict)`, `get_group(name)`, `get_collider(name)` |
| `SpringChainGroup` (Resource) | `root_pattern`, `member_pattern`, `stiffness` (root, tip), `drag`, `gravity`, `radius`, `end_length`, `center`, `rotation_axis`, `inertia_gain`, `inertia_max`, `collider_names`, `overrides`, `rows` |
| `SpringColliderDef` (Resource) | `shape` (CAPSULE / SPHERE / PLANE), `bone`, `radius`, `height`, `offset`, `rotation_degrees` |
| `InertiaFeeder` (Node) | `target`, `time_constant` (0.08 s), `teleport_distance` (2 m), `reset_on_teleport`, `add_simulator(sim, gain, max)`, `step(pos, dt)`, `reset_state()`, signal `teleported` |
| `ScaleBaker` (RefCounted) | `static bake_node_scale(model, anim_player = null) -> float`, `static bake(root, skeleton, s, anim_player = null)`, `static scaled_mesh(mesh, s)` |
| `ClothProbe` (Node) | `simulators`, `reference_volumes` (the legs to test, as `SpringColliderDef`), `flare_bone`, `phase`, `surface_samples`, `attach()`, `sample()`, `report()`, `get_chain_points()`, `depth_at(p)`, `save_csv(path)` |

## How it works

![What SpringRig builds from a config: chain groups, colliders, the centre node, per-joint rows, inertia](docs/images/build_pipeline.png)

One group becomes one `SpringBoneSimulator3D`; one chain becomes one of its settings. Colliders become `SpringBoneCollisionCapsule3D` / `Sphere3D` / `Plane3D` children of the simulator, only those named in the group's `colliders`.

### Inertia

![Root position to velocity, acceleration, smoothing (time constant 0.08 s), gain, external_force. Below: skirt flare with gains 0, 0.05 and 0.2](docs/images/inertia_feed.png)

With a centre that moves and turns with the figure, a steady walk does not drag the hem behind, but starts and stops are no longer felt either. Every frame `InertiaFeeder` takes the root's horizontal velocity, differentiates it, smooths the acceleration exponentially (time constant 0.08 s), and sets `external_force = -acceleration x gain` (capped). At a steady speed the acceleration is zero, so it does nothing during steady travel. A jump of more than 2 m in one frame is a teleport: the history is dropped.

### Values

![Skirt values: stiffness 2.0 to 0.9, drag 0.6, gravity 0.4, joint radius 0.015 m and others](docs/images/tuned_values.png)

The values were tuned in the project this kit comes from (a humanoid character of an unpublished game). `demo/skirt_rig.json` uses the same values.

## Measurements

### Demo figure (reproducible in this repository)

Conditions: the procedural figure of `demo/demo_figure.gd` (hips at 0.95 m, thigh radius 0.065 m, shin 0.05 m, skirt of 12 chains x 5 bones, 0.55 m long) on the course of `demo/demo_course.gd` (idle, walk at 1.2 m/s, 180 degree turn in 0.15 s, walk, run at 3.0 m/s, dead stop, 5 m teleport). Godot 4.7-stable (official), Windows 11, `--headless --fixed-fps 30`. Penetration = depth of joints and tips inside the leg cylinders (the same size as the colliders). Numbers as printed by `python scripts/make_figures.py`.

| Phase | No springs (fixed to the hips) | Springs, no leg colliders | Springs + colliders |
| --- | --- | --- | --- |
| Walk: deepest joint / joints inside at once | 3.9 cm / 6 | 5.4 cm / 8 | **0 cm / 0** |
| Walk: frames with a joint inside | 58 / 90 | 65 / 90 | **0 / 90** |
| Run: deepest joint / joints inside at once | 5.9 cm / 7 | 6.4 cm / 9 | **0 cm / 0** |
| Run: frames with a joint inside | 41 / 45 | 44 / 45 | **0 / 45** |
| Between chains (3 points per row), deepest: walk / run | 4.7 / 5.2 cm | 4.9 / 6.1 cm | 3.3 / 5.2 cm |
| Tip speed, max (in the figure's frame): walk / run | 0.09 / 0.23 m/s | 0.70 / 0.97 m/s | 1.04 / 2.62 m/s |
| Skirt flare, max: walk / run | 0.23 / 0.23 m | 0.32 / 0.35 m | 0.32 / 0.39 m |

- Standing still, the mean tip speed is 0.020 m/s (no visible jitter from the springs).
- Colliders act on joints only. Between chains (where the cloth is) the skirt still enters the legs by 3.3 cm at a walk and 5.2 cm at a run with colliders (see "Limits and known issues").

Inertia gain (largest flare in the 1.5 s after the dead stop; mean tip speed during the turn):

| Gain | Flare after the stop | Tip speed in the turn |
| --- | --- | --- |
| 0 (off) | 0.322 m | 0.39 m/s |
| 0.05 (skirt default) | 0.436 m | 0.95 m/s |
| 0.2 | 0.462 m | 1.25 m/s |

Teleport (5 m): tip jump on that frame (in the figure's frame) and the largest tip speed in the 1.5 s after:

| Centre and reset | Jump | Largest after |
| --- | --- | --- |
| World, no reset | 0.785 m | 32.4 m/s |
| World, the engine's `reset()` | one frame with a 0.70 m flare, then a 24.1 m/s snap back | — |
| World, `SpringRig.reset_simulator()` (effective that frame) | 0.028 m | 0.12 m/s |
| Node moving with the figure, no reset | 0.000 m | 0.00 m/s |
| Node moving with the figure, reset | 0.028 m | 0.12 m/s |

Frame rate (largest tip speed in the run):

| Springs updated in | 30 fps | 60 fps |
| --- | --- | --- |
| Process frames (engine default) | 2.622 m/s | 3.102 m/s |
| Physics frames (`use_physics_step`, 60 Hz) | 3.102 m/s | 3.102 m/s |

Scale: at 1.5x, the walking flare is 0.468 m baked (1.47x the 1x figure) and 0.478 m with the scale left on the node (1.50x). Gravity and stiffness do not scale with length, so baking changes the swing by about 2 %.

### The source project (not reproducible here, for reference)

Conditions: a humanoid character of an unpublished game (skirt 12 chains x 5 bones, back hair 7 x 6), Godot 4.7.2, the headless measuring script that `ClothProbe` comes from. Penetration was counted against leg radii measured from the body mesh.

| What | Result |
| --- | --- |
| Walk: joints inside / deepest | no springs 14 / 10.2 cm -> springs + colliders 8 / 2.3 cm (30 fps), 8 / 1.9 cm (60 fps) |
| Run: same | 15 / 9.2 cm -> 6 / 3.8 cm (30 fps), 7 / 7.8 cm (60 fps) |
| Per-joint values not put back after the first update | hem tips up to 9 m/s, flare up to 1.16 m |
| World centre | the hem trailed during a steady walk (flare 0.66 m) |
| A centre node that moved with the figure but did not turn | colliders worked at heading 0 only; after a 180 degree turn the legs went through the skirt |
| 30 vs 60 fps | back-hair tip speed peaks of 0.8 and 2.0 m/s |
| Scale on the node vs baked | walking flare 0.456 / 0.455 m, no difference (4.7.2) |
| Soft values on the edge chains of the back hair | slid off the shoulder 0.9 s after a stop (tip 2.07 m/s, 60 fps); stiffer edges: 0.71 m/s |

## Design decisions

- **Swinging parts hang on spring bones only, with no leg weights; colliders keep them out of the legs.** This is the source project owner's rule. With thigh weights on skirt vertices, the cloth stretches with the leg when it steps forward (automatic weights stretched edges up to 22x in the source project). The demo skirt is weighted to its chain bones only; leg capsules and knee spheres push it out.
- **The centre is a node that moves and turns with the figure.** A world centre made the hem trail during a walk, and a node that did not turn lost the colliders after a turn (table above).
- **Inertia comes back as a force.** The figure's motion lost to the moving centre is put back, acceleration only, through `external_force`. Twice-differentiated positions vary from frame to frame, so the acceleration is smoothed first; 0.08 s is the value used in the source project.
- **Resets take effect on the same frame.** In 4.7, `reset()` defers the re-initialisation to the next frame, so a teleport shows one frame of stretched chains. `SpringRig.reset_simulator()` sets `mutable_bone_axes` to its own value, which marks every setting for re-initialisation at once (this relies on the 4.7 implementation).
- **Scale is baked.** The skeleton and the nodes above it stay at scale 1, as the class reference asks. In 4.7 the node scale gave nearly the same result (tables above).

### Tried and dropped (source project)

- Higher drag: after a stop the hem kept drifting and settled later. A stiffer hem settled sooner.
- Raising drag for a while after a teleport (0.5 to 1.2 s): the hem started to swing when drag came back down.
- Advancing the skeleton 60 times by hand after a reset (`MANUAL` update) to let the cloth settle: it did not settle and jumped at 14 m/s.
- Limiting rotation to one axis (opening outwards): more penetration (cloth vertices inside a leg at a walk 463 -> 1,471).
- Lowering the inertia gain to 0.025 to reduce the running flare: almost no change (0.825 -> 0.85 to 0.87 m). The leg colliders pushed the hem out.
- Colliders at the measured leg size: at rest the joints were already inside and were pushed out, flaring the skirt. About 2 cm thinner worked.
- Advancing the skeleton by hand for measurements (`MANUAL` + `advance()`): the springs produced no result. Measurements run the engine loop instead (this addon's probe too).

## Limits and known issues

- **The swing depends on the frame rate.** In 4.7, `SpringBoneSimulator3D` multiplies the velocity by `(1 - drag)` on every update and adds stiffness and gravity as `x delta` displacements (`_process_joints` in the engine source). More updates per second change the swing: in the demo, the running tip speed peaked at 2.62 m/s at 30 fps and 3.10 m/s at 60 fps. With `use_physics_step` the springs run in physics frames (60 Hz by default) and 30 and 60 fps give identical numbers. Changing `physics_ticks_per_second` still changes the swing; there is no correction of the values for the step size.
- **No constraints between chains.** Nothing keeps neighbouring chains at a distance, so a leg between two chains still cuts into the cloth (5.2 cm in the demo run), and a running hem can turn angular. [godot-bone-cloth](https://github.com/pulppixel/godot-bone-cloth) (MIT, KawaiiPhysics port, C++ GDExtension) has neighbour constraints; its v0.2.0 was marked unstable as of 2026-11. It has not been compared with this addon.
- **Colliders act on joints (points with a radius) only**, not on cloth vertices. `ClothProbe.surface_samples` approximates the cloth by straight lines between chains, not by skinned vertices.
- **No Y-shaped chains** (engine limit). `find_chains` follows the first matching child at a fork.
- **`reset_simulator()` relies on the 4.7 implementation.** It becomes unnecessary if `reset()` takes effect immediately in a later version.
- With `InertiaFeeder` updating itself, the force can lag one frame depending on the order of your movement script and the skeleton. When the order matters, set `auto_update = false` and call `step()` yourself (the demo course does).
- Inertia is horizontal only (no vertical push from jumps).

## Tests

```bash
godot --headless --path . --import
godot --headless --fixed-fps 30 --path . -s tests/run_tests.gd
godot --headless --fixed-fps 60 --path . -s tests/run_tests.gd
```

The demo figure walks the course and 14 checks run: JSON parsing; building (chains, overrides, centre node, collider count); per-joint rows land after the first update; with colliders no joint enters a leg (0.5 cm or less) and without them some do (3 cm or more); tip speed (2 m/s or less at a walk); stillness when standing; a bound on the flare; the teleport reset; the inertia gain changes the swing at the stop; `ScaleBaker`; physics frames give the same result at 30 and 60 fps (two more Godot processes are started to compare). CI runs Godot 4.7 headless on ubuntu ([.github/workflows/ci.yml](.github/workflows/ci.yml)).

For numbers only, `godot --headless --fixed-fps 30 --path . -s tools/measure.gd -- [--no-colliders] [--inertia 0.2] [--physics] [--csv out.csv]` prints the per-phase report as JSON.

## Regenerating the figures

```bash
pip install matplotlib numpy
python scripts/make_figures.py --godot <path to the godot executable>
```

It runs Godot headless (no window), keeps the CSV in `out/figdata/`, and draws the four images in `docs/images/`.

The 3D images (`hero_3d.png`, `hero_3d.gif`) need Blender (checked with 5.1) and Pillow.

```bash
pip install pillow matplotlib
python scripts/make_render.py --godot <path to godot> --blender <path to blender>
```

Godot writes every frame from 1.5 to 7.5 s to `out/render/*.json` (`tools/measure.gd --record`), Blender renders them in the background (`-b`, EEVEE), and Pillow adds the labels.

## License

MIT ([LICENSE](LICENSE)). No models, trained weights or external data are used. The demo figure and skirt are generated by script.

| Used | For | License |
| --- | --- | --- |
| Godot Engine 4.7 | running, tests | MIT |
| matplotlib | figures (optional) | matplotlib License (PSF-style) |
| NumPy | figures (optional) | BSD-3-Clause |
| Blender | 3D images (optional, used as a tool) | GPL-2.0-or-later (does not extend to the rendered images) |
| Pillow | labels and GIF of the 3D images (optional) | MIT-CMU (HPND) |
