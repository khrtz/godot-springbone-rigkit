"""Makes the 3D hero images: the demo walk and run, without and with leg colliders, rendered in Blender.

    python scripts/make_render.py --godot <godot executable> --blender <blender executable>

1. Godot (--headless) plays the demo course twice and records every frame from 1.5 to 7.5 s
   (tools/measure.gd --record): skirt joints, which of them are inside a leg, legs, torso.
2. Blender (-b, no window) renders them side by side (scripts/render_blender.py, EEVEE).
3. Pillow adds the labels and writes docs/images/hero_3d.png (the deepest frame) and
   docs/images/hero_3d.gif (5.0-7.5 s: walking back, then running, at 15 fps).
Needs Pillow and matplotlib (for the DejaVu Sans font file).
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
from pathlib import Path

import matplotlib
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out" / "render"
IMG = ROOT / "docs" / "images"
FONT = Path(matplotlib.__file__).parent / "mpl-data" / "fonts" / "ttf" / "DejaVuSans.ttf"
DARK = (34, 36, 40)
RED = (224, 40, 30)
GIF_FROM, GIF_TO, GIF_STEP = 5.0, 7.5, 2     # 30 fps recording, every 2nd frame = 15 fps
PHASE = {"walk": "walk", "walk_back": "walk", "turn": "turn", "run": "run", "stop": "stop", "idle": "idle"}


def record(godot: str) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT.parent / ".gdignore").touch()   # keep Godot from importing the outputs
    for name, extra in (("without", ["--no-colliders"]), ("with", [])):
        subprocess.run([godot, "--headless", "--fixed-fps", "30", "--path", str(ROOT), "-s", "res://tools/measure.gd", "--",
                        *extra, "--record", str(OUT / f"{name}.json"), "--from", "1.5", "--to", "7.5"],
                       check=True, capture_output=True)


def render(blender: str, out: Path, extra: list[str]) -> None:
    subprocess.run([blender, "-b", "--python", str(ROOT / "scripts" / "render_blender.py"), "--",
                    "--without", str(OUT / "without.json"), "--with", str(OUT / "with.json"),
                    "--out", str(out), "--engine", "eevee", *extra], check=True, capture_output=True)


def label(im: Image.Image, caption: str) -> Image.Image:
    w, h = im.size
    d = ImageDraw.Draw(im)
    big = ImageFont.truetype(str(FONT), max(15, int(h * 0.045)))
    small = ImageFont.truetype(str(FONT), max(13, int(h * 0.036)))
    for x, text in ((0.33, "no leg colliders"), (0.68, "leg colliders (SpringRig)")):
        d.text((w * x, h * 0.04), text, font=big, fill=DARK, anchor="mt")
    # caption: a red dot and the text, bottom left
    r = int(h * 0.013)
    cx, cy = int(w * 0.02) + r, int(h * 0.94)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=RED)
    d.text((cx + 2 * r, cy), caption, font=small, fill=DARK, anchor="lm")
    return im


def shared_palette(frames: list[Image.Image]) -> Image.Image:
    """One palette for the whole GIF. The red joints cover a tiny part of each frame, so a palette
    made from the pixels alone drops them: every reddish pixel of every frame is added as a block."""
    import numpy as np
    w, h = frames[0].size
    sample = frames[:: max(1, len(frames) // 6)]
    reds = []
    for im in frames:
        a = np.asarray(im).reshape(-1, 3).astype(int)
        reds.append(a[(a[:, 0] > a[:, 1] + 50) & (a[:, 0] > a[:, 2] + 50)])
    reds = np.concatenate(reds) if reds else np.zeros((0, 3), int)
    rows = max(1, int(len(reds) * 6 / w) + 1)
    block = np.zeros((rows * w, 3), np.uint8)
    if len(reds):
        block[:] = np.resize(reds, (rows * w, 3)).astype(np.uint8)
    montage = Image.new("RGB", (w, h * len(sample) + rows))
    for k, im in enumerate(sample):
        montage.paste(im, (0, k * h))
    montage.paste(Image.fromarray(block.reshape(rows, w, 3)), (0, h * len(sample)))
    return montage.quantize(colors=160, method=Image.Quantize.MEDIANCUT)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    ap.add_argument("--blender", default=os.environ.get("BLENDER", "blender"))
    ap.add_argument("--reuse", action="store_true", help="skip the Godot runs")
    a = ap.parse_args()
    if not a.reuse:
        record(a.godot)
    frames = json.loads((OUT / "without.json").read_text())["frames"]
    deepest = max(frames, key=lambda f: sum(sum(c) for c in f["inside"]))
    t_still = deepest["t"]
    n_in = sum(sum(c) for c in deepest["inside"])
    render(a.blender, OUT / "still", ["--still", f"{t_still:.4f}", "--width", "1600", "--height", "800", "--samples", "64"])
    still = Image.open(OUT / "still" / "still.png").convert("RGB").resize((1200, 600), Image.LANCZOS)
    label(still, f"skirt joint inside a leg ({n_in} at t = {t_still:.2f} s, {PHASE.get(deepest['phase'], deepest['phase'])})   demo figure, 30 fps")
    IMG.mkdir(parents=True, exist_ok=True)
    still.save(IMG / "hero_3d.png")
    fdir = OUT / "frames"
    for p in fdir.glob("f*.png") if fdir.exists() else []:
        p.unlink()
    render(a.blender, fdir, ["--from", str(GIF_FROM), "--to", str(GIF_TO), "--step", str(GIF_STEP),
                             "--width", "800", "--height", "400", "--samples", "24"])
    sel = [f for f in frames if GIF_FROM - 1e-4 <= f["t"] <= GIF_TO + 1e-4][::GIF_STEP]
    rgb = []
    for i, f in enumerate(sel):
        im = Image.open(fdir / f"f{i:04d}.png").convert("RGB")
        rgb.append(label(im, f"skirt joint inside a leg   t = {f['t']:.2f} s, {PHASE.get(f['phase'], f['phase'])}"))
    imgs = [im.quantize(palette=shared_palette(rgb), dither=Image.Dither.NONE) for im in rgb]
    imgs[0].save(IMG / "hero_3d.gif", save_all=True, append_images=imgs[1:], duration=67, loop=0, optimize=True)
    print("still t=%.3f joints inside=%d, gif frames=%d, gif size=%d bytes" % (
        t_still, n_in, len(imgs), (IMG / "hero_3d.gif").stat().st_size))


if __name__ == "__main__":
    main()
