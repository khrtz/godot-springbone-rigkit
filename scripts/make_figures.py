"""Regenerates the README figures in docs/images/ from headless runs of the demo.

    python scripts/make_figures.py --godot /path/to/godot   (or set GODOT)

Runs tools/measure.gd several times (Godot --headless, no window, no GPU), keeps the CSV/JSON in
out/figdata/, prints the numbers the README quotes, and draws:
  hero_penetration.png   leg penetration of the skirt joints over the demo course, with / without colliders
  build_pipeline.png     JSON config -> simulators, chains, colliders, centre node, rows, feeder
  inertia_feed.png       root motion -> smoothed acceleration -> external_force, and its effect on a stop
  tuned_values.png       the skirt values and where they come from
Needs matplotlib and numpy.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import subprocess
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import Circle, FancyArrowPatch, Polygon, Rectangle  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out" / "figdata"
IMG = ROOT / "docs" / "images"

ACCENT = "#1f5fd6"
GRAY = "#8a8f98"
LIGHT = "#e6e8ec"
DARK = "#222428"
PHASES = [("idle", 0.0, 1.5), ("walk", 1.5, 4.5), ("turn", 4.5, 4.65), ("walk back", 4.65, 6.0),
          ("run", 6.0, 7.5), ("stop", 7.5, 9.0), ("after teleport", 9.0, 10.5)]

plt.rcParams.update({
    "font.family": "DejaVu Sans",
    "font.size": 14,
    "axes.edgecolor": "#444",
    "axes.labelcolor": DARK,
    "xtick.color": DARK,
    "ytick.color": DARK,
    "axes.spines.top": False,
    "axes.spines.right": False,
    "figure.facecolor": "white",
    "axes.facecolor": "white",
    "savefig.facecolor": "white",
})


def run(godot: str, fps: int, *opts: str) -> dict:
    cmd = [godot, "--headless", "--fixed-fps", str(fps), "--path", str(ROOT), "-s", "res://tools/measure.gd", "--", *opts]
    out = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", check=True).stdout
    line = next(x for x in out.splitlines() if x.startswith("REPORT "))
    return json.loads(line[7:])


def read_csv(p: Path) -> dict[str, list]:
    rows = list(csv.DictReader(open(p, encoding="utf-8")))
    cols = {k: [] for k in rows[0].keys()}
    for r in rows:
        for k, v in r.items():
            cols[k].append(v if k == "phase" else float(v))
    return cols


def collect(godot: str) -> dict:
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT.parent / ".gdignore").touch()   # keep Godot from importing the outputs
    rep = {}
    rep["with"] = run(godot, 30, "--csv", str(OUT / "with.csv"))
    rep["without"] = run(godot, 30, "--no-colliders", "--csv", str(OUT / "without.csv"))
    rep["rigid"] = run(godot, 30, "--no-springs", "--csv", str(OUT / "rigid.csv"))
    for k in ("0", "0.2"):
        rep["inertia_" + k] = run(godot, 30, "--inertia", k, "--csv", str(OUT / f"inertia_{k}.csv"))
    rep["world_noreset"] = run(godot, 30, "--center", "world", "--no-reset")
    rep["world_reset"] = run(godot, 30, "--center", "world")
    rep["node_noreset"] = run(godot, 30, "--no-reset")
    for fps in (30, 60):
        rep[f"process_{fps}"] = run(godot, fps)
        rep[f"physics_{fps}"] = run(godot, fps, "--physics")
    rep["scale15_baked"] = run(godot, 30, "--scale", "1.5")
    rep["scale15_node"] = run(godot, 30, "--scale", "1.5", "--no-bake")
    # the walk frame where the joints go deepest without colliders, drawn in the hero
    wo = read_csv(OUT / "without.csv")
    # (after the first step, when the gait has reached its full swing)
    best = max((i for i, p in enumerate(wo["phase"]) if p == "walk" and wo["t"][i] > 2.5), key=lambda i: wo["pen_depth"][i])
    t = wo["t"][best]
    rep["snapshot_t"] = t
    run(godot, 30, "--no-colliders", "--points", str(OUT / "pts_without.json"), "--at", f"{t:.4f}")
    run(godot, 30, "--points", str(OUT / "pts_with.json"), "--at", f"{t:.4f}")
    (OUT / "reports.json").write_text(json.dumps(rep, indent=1), encoding="utf-8")
    return rep


def phase_bands(ax, ymax: float, labels: bool = True) -> None:
    for i, (name, a, b) in enumerate(PHASES):
        if i % 2 == 1:
            ax.axvspan(a, b, color="#f3f4f6", zorder=0, lw=0)
        if labels and b - a > 0.5:
            ax.text((a + b) / 2, ymax, name, ha="center", va="top", fontsize=12, color="#555")


def _seg_depth(p, leg) -> float:
    a, b, r = leg["a"], leg["b"], leg["r"]
    ab = [b[i] - a[i] for i in range(3)]
    ap = [p[i] - a[i] for i in range(3)]
    L2 = sum(x * x for x in ab) or 1.0
    t = max(0.0, min(1.0, sum(ap[i] * ab[i] for i in range(3)) / L2))
    q = [a[i] + ab[i] * t for i in range(3)]
    return r - sum((p[i] - q[i]) ** 2 for i in range(3)) ** 0.5


def section_row(snap: dict) -> int:
    """The joint row (from the waist) that went deepest into a leg in this snapshot."""
    best, row = -1.0, 1
    for ch in snap["chains"]:
        for j, p in enumerate(ch[1:], start=1):
            d = max(_seg_depth(p, leg) for leg in snap["legs"])
            if d > best:
                best, row = d, j
    return row


def draw_section(ax, snap: dict, row: int, title: str, color: str) -> None:
    """Top view of one ring of skirt joints and the legs cut at that ring's height (x right, z forward)."""
    import numpy as np
    pts = [ch[row] for ch in snap["chains"]]
    y = sum(p[1] for p in pts) / len(pts)
    for leg in snap["legs"]:
        a, b, r = np.array(leg["a"]), np.array(leg["b"]), leg["r"]
        d = b - a
        if abs(d[1]) < 1e-6:
            continue
        t = (y - a[1]) / d[1]
        if not -0.05 <= t <= 1.05:
            continue
        c = a + d * t
        dh = np.array([d[0], d[2]])
        n = np.linalg.norm(dh)
        u = dh / n if n > 1e-6 else np.array([1.0, 0.0])
        major = r * np.linalg.norm(d) / abs(d[1])
        ang = np.linspace(0, 2 * np.pi, 60)
        xs = c[0] + u[0] * major * np.cos(ang) - u[1] * r * np.sin(ang)
        zs = c[2] + u[1] * major * np.cos(ang) + u[0] * r * np.sin(ang)
        ax.fill(xs, zs, fc=LIGHT, ec="#9aa0a8", lw=1.2, zorder=1)
    ring = pts + [pts[0]]
    ax.plot([p[0] for p in ring], [p[2] for p in ring], color=color, lw=1.6, zorder=2)
    for p in pts:
        inside = max(_seg_depth(p, leg) for leg in snap["legs"]) > 0
        ax.scatter([p[0]], [p[2]], s=46, zorder=3, color="white" if inside else color, edgecolors=color, linewidths=2)
    ax.annotate("front", xy=(0, 0.45), xytext=(0, 0.355), ha="center", fontsize=11, color="#555",
                arrowprops=dict(arrowstyle="-|>", color="#555", lw=1))
    ax.set_aspect("equal")
    ax.set_xlim(-0.33, 0.33)
    ax.set_ylim(-0.33, 0.47)
    ax.set_xticks([])
    ax.set_yticks([])
    for sp in ax.spines.values():
        sp.set_visible(False)
    ax.set_title(title, fontsize=14, color=DARK)


def fig_hero(rep: dict) -> None:
    wi = read_csv(OUT / "with.csv")
    wo = read_csv(OUT / "without.csv")
    sw = json.loads((OUT / "pts_with.json").read_text())
    so = json.loads((OUT / "pts_without.json").read_text())
    snap_w = next(iter(sw.values()))
    snap_o = next(iter(so.values()))
    row = section_row(snap_o)
    fig = plt.figure(figsize=(12, 5.4), dpi=100)
    gs = fig.add_gridspec(1, 3, width_ratios=[1, 1, 2.5], wspace=0.06)
    draw_section(fig.add_subplot(gs[0]), snap_o, row, "no leg colliders", GRAY)
    draw_section(fig.add_subplot(gs[1]), snap_w, row, "leg colliders", ACCENT)
    fig.text(0.205, 0.07, "open dot = joint inside a leg", ha="center", fontsize=12, color="#444")
    ax = fig.add_subplot(gs[2])
    ymax = 9.0
    phase_bands(ax, ymax)
    ax.plot(wo["t"], [d * 100 for d in wo["pen_depth"]], color=GRAY, lw=1.8, label="no leg colliders")
    ax.plot(wi["t"], [d * 100 for d in wi["pen_depth"]], color=ACCENT, lw=2.4, label="leg colliders (SpringRig)")
    ax.axvline(rep["snapshot_t"], color=DARK, lw=1, ls=":")
    ax.set_ylim(-0.2, ymax)
    ax.set_xlim(0, 10.5)
    ax.set_xlabel("time (s), demo course at 30 fps")
    ax.set_ylabel("deepest skirt joint inside a leg (cm)")
    ax.legend(loc="upper left", bbox_to_anchor=(0.0, 0.91), frameon=False, fontsize=13, ncol=2)
    ax.text(10.4, 0.35, "0 cm in every phase", ha="right", fontsize=12, color=ACCENT)
    fig.suptitle("Skirt joints vs. legs: ring of joint %d seen from above at t = %.2f s (left), deepest joint over the course (right)"
                 % (row, rep["snapshot_t"]), fontsize=14, x=0.5, y=0.985)
    fig.subplots_adjust(left=0.01, right=0.99, bottom=0.12, top=0.86)
    fig.savefig(IMG / "hero_penetration.png")
    plt.close(fig)


def box(ax, x, y, w, h, text, accent=False, fs=13):
    ax.add_patch(Rectangle((x, y), w, h, fc=ACCENT if accent else "white", ec=ACCENT if accent else "#9aa0a8", lw=1.5))
    ax.text(x + w / 2, y + h / 2, text, ha="center", va="center", fontsize=fs, color="white" if accent else DARK,
            linespacing=1.35)


def arrow(ax, x0, y0, x1, y1):
    ax.add_patch(FancyArrowPatch((x0, y0), (x1, y1), arrowstyle="-|>", mutation_scale=16, color="#555", lw=1.4))


def fig_pipeline() -> None:
    fig, ax = plt.subplots(figsize=(12, 6.6), dpi=100)
    ax.set_xlim(0, 120)
    ax.set_ylim(-2, 70)
    ax.axis("off")
    box(ax, 2, 40, 24, 16, "skirt_rig.json\nor SpringRigConfig\n(Resource)")
    box(ax, 34, 40, 22, 16, "SpringRig.build()\nlength_scale\napplied", accent=True)
    arrow(ax, 26, 48, 34, 48)
    rows = [
        (51, "chain groups", "regex root / member on bone names\n-> one SpringBoneSimulator3D per group,\n    one setting per chain"),
        (38, "colliders", "capsule / sphere on a bone, plane in\nskeleton space -> SpringBoneCollision*3D\nchildren of the simulator"),
        (25, "centre node", "SpringCenter under the skeleton's parent:\nmoves and turns with the figure"),
        (12, "rows", "per-joint values wait for the joint list:\nset on the first update, then reset"),
        (-1, "inertia", "InertiaFeeder: -k * smoothed root\nacceleration -> external_force"),
    ]
    for y, name, text in rows:
        yy = y + 2
        box(ax, 64, yy, 15, 9, name, fs=13)
        ax.text(81, yy + 4.5, text, va="center", fontsize=12, color=DARK, linespacing=1.3)
        arrow(ax, 56, 48, 64, yy + 4.5)
    box(ax, 2, 8, 24, 22, "Skeleton3D\n(scale 1)\n\nScaleBaker moved\nthe model's scale\ninto bones + meshes")
    arrow(ax, 14, 30, 40, 40)
    box(ax, 34, 8, 22, 22, "ClothProbe\n\npenetration, tip\nspeed, flare per\nphase (headless)")
    ax.text(2, 69, "What SpringRig builds from one config", fontsize=15, ha="left", va="top", color=DARK)
    fig.subplots_adjust(left=0.01, right=0.99, bottom=0.01, top=0.99)
    fig.savefig(IMG / "build_pipeline.png")
    plt.close(fig)


def fig_inertia() -> None:
    fig = plt.figure(figsize=(12, 7.2), dpi=100)
    top = fig.add_axes([0.0, 0.62, 1.0, 0.36])
    top.set_xlim(0, 120)
    top.set_ylim(0, 30)
    top.axis("off")
    steps = [("root position p\n(every frame)", 15), ("v = Δp / Δt\n(horizontal)", 14), ("a = Δv / Δt", 12),
             ("smoothed ā:\nā += (a − ā)(1 − e^(−Δt/τ))\nτ = 0.08 s", 26), ("F = −k · ā\n|F| ≤ max", 14),
             ("external_force\nof each simulator", 19)]
    x = 1.0
    for i, (s, w) in enumerate(steps):
        if i:
            arrow(top, x - 3.0, 16, x, 16)
        box(top, x, 7, w, 18, s, accent=(i == 5), fs=12)
        x += w + 3.0
    top.text(1, 3.5, "A jump over 2 m in one frame = teleport: history cleared, simulators reset (optional).",
             fontsize=12, color="#444")
    ax = fig.add_axes([0.08, 0.1, 0.9, 0.44])
    data = [("0", GRAY, 1.6, "k = 0 (no feed)"), ("0.05", ACCENT, 2.4, "k = 0.05 (skirt default)"),
            ("0.2", DARK, 1.4, "k = 0.2")]
    ymax = 0.52
    phase_bands(ax, ymax)
    for k, col, lw, lab in data:
        d = read_csv(OUT / ("with.csv" if k == "0.05" else f"inertia_{k}.csv"))
        ax.plot(d["t"], d["flare"], color=col, lw=lw, label=lab, ls="--" if k == "0.2" else "-")
    ax.set_xlim(0, 10.5)
    ax.set_ylim(0.15, ymax)
    ax.set_xlabel("time (s), demo course at 30 fps")
    ax.set_ylabel("skirt flare (m)")
    ax.legend(loc="lower left", bbox_to_anchor=(0.0, 0.02), frameon=False, fontsize=12, ncol=3)
    fig.savefig(IMG / "inertia_feed.png")
    plt.close(fig)


def fig_values() -> None:
    rows = [
        ("stiffness", "2.0 at the waist -> 0.9 at the hem", "linear curve down each chain"),
        ("drag", "0.6", "higher drag settled slower after a stop (source)"),
        ("gravity", "0.4", ""),
        ("joint radius", "0.015 m", "joints are points: the radius keeps them off the legs"),
        ("end length", "0.1 m", "virtual tail past the last bone"),
        ("centre", "node that moves and turns", "world centre: the hem trails at a walk (demo flare 0.55 vs 0.32 m)"),
        ("inertia gain / max", "skirt 0.05 / 0.6, back hair 0.04 / 0.5", "side locks 0.02 / 0.3 (source)"),
        ("smoothing τ", "0.08 s", "starts, stops and turns swing the cloth; steady travel does not"),
        ("teleport", "jump > 2 m in one frame", "reset, or keep when every chain uses the centre node"),
        ("leg colliders", "demo: the leg radius", "source: leg radius − ~2 cm; at full size the joints\nstarted inside the legs and were pushed out"),
    ]
    fig, ax = plt.subplots(figsize=(12, 6.3), dpi=100)
    ax.axis("off")
    cols = ["parameter", "value", "note"]
    xs = [0.01, 0.22, 0.56]
    y = 0.95
    for x, c in zip(xs, cols):
        ax.text(x, y, c, fontsize=14, fontweight="bold", color=DARK, transform=ax.transAxes, va="center")
    ax.plot([0.01, 0.99], [y - 0.045, y - 0.045], color=ACCENT, lw=2, transform=ax.transAxes)
    dy = 0.087
    for i, (a, b, c) in enumerate(rows):
        yy = y - 0.1 - i * dy
        if i % 2 == 0:
            ax.add_patch(Rectangle((0.0, yy - dy / 2), 1.0, dy, transform=ax.transAxes, fc="#f3f4f6", ec="none"))
        ax.text(xs[0], yy, a, fontsize=13, color=DARK, transform=ax.transAxes, va="center")
        ax.text(xs[1], yy, b, fontsize=13, color=DARK, transform=ax.transAxes, va="center")
        ax.text(xs[2], yy, c, fontsize=12, color="#444", transform=ax.transAxes, va="center", linespacing=1.2)
    ax.set_title("Skirt spring values (demo/skirt_rig.json). (source) = measured in the project the kit comes from",
                 fontsize=13, color=DARK, loc="left")
    fig.subplots_adjust(left=0.02, right=0.98, bottom=0.02, top=0.93)
    fig.savefig(IMG / "tuned_values.png")
    plt.close(fig)


def summary(rep: dict) -> None:
    def ph(r, p, k):
        return r[p][k]

    print("snapshot t =", rep["snapshot_t"])
    print("phase  | joints depth cm (rigid / no colliders / colliders) | surface depth cm (no col / col) | tip v max (rigid/noc/col)")
    for p in ("walk", "turn", "walk_back", "run", "stop"):
        print(p, [round(ph(rep[k], p, "pen_depth_max") * 100, 1) for k in ("rigid", "without", "with")],
              [ph(rep[k], p, "pen_points_max") for k in ("rigid", "without", "with")],
              [round(ph(rep[k], p, "surface_pen_depth_max") * 100, 1) for k in ("rigid", "without", "with")],
              [round(ph(rep[k], p, "tip_speed_max"), 2) for k in ("rigid", "without", "with")],
              [round(ph(rep[k], p, "flare_max"), 3) for k in ("rigid", "without", "with")])
    print("idle tip mean", round(rep["with"]["idle"]["tip_speed_mean"], 3))
    for k in ("inertia_0", "with", "inertia_0.2"):
        print(k, "stop flare", round(rep[k]["stop"]["flare_max"], 3), "turn mean tip", round(rep[k]["turn"]["tip_speed_mean"], 2),
              "stop tip max", round(rep[k]["stop"]["tip_speed_max"], 2))
    for k in ("world_noreset", "world_reset", "node_noreset", "with"):
        print(k, "teleport jump", round(rep[k]["teleport_tip_jump"], 3), "after tip max", round(rep[k]["after_teleport"]["tip_speed_max"], 2))
    for k in ("process_30", "process_60", "physics_30", "physics_60"):
        print(k, "run tip max", round(rep[k]["run"]["tip_speed_max"], 3), "walk tip max", round(rep[k]["walk"]["tip_speed_max"], 3),
              "stop flare", round(rep[k]["stop"]["flare_max"], 3))
    for k in ("with", "scale15_baked", "scale15_node"):
        print(k, "walk flare", round(rep[k]["walk"]["flare_max"], 3), "run flare", round(rep[k]["run"]["flare_max"], 3))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    ap.add_argument("--reuse", action="store_true", help="draw from out/figdata without running Godot")
    a = ap.parse_args()
    IMG.mkdir(parents=True, exist_ok=True)
    rep = json.loads((OUT / "reports.json").read_text()) if a.reuse else collect(a.godot)
    summary(rep)
    fig_hero(rep)
    fig_pipeline()
    fig_inertia()
    fig_values()


if __name__ == "__main__":
    main()
