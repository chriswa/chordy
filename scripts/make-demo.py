#!/usr/bin/env python3
"""Cuts the demo video out of a recorded tour (scripts/record-demo.sh).

The storyboard below is the script: each shot is a stretch of the
recording between two marks (Demo/Tour/DemoTour.swift writes them), played
at some speed, with a caption beside the phone and a line of narration.
Narration is Kokoro TTS; each line's length is checked against its shots.

  build/demo-venv/bin/python scripts/make-demo.py [Demo/out]

It also writes the README's screenshots, docs/screenshots/.

Needs Pillow (python3 -m venv build/demo-venv && build/demo-venv/bin/pip
install pillow), ffmpeg, and Kokoro (KOKORO_PYTHON: a Python with the
kokoro package and its model downloaded).
"""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / "Demo/out").resolve()
KOKORO = os.environ.get("KOKORO_PYTHON", str(Path.home() / "Library/Application Support/vibagame/speech/kokoro/venv/bin/python"))
VOICE = os.environ.get("DEMO_VOICE", "af_heart")

W, H, FPS = 1920, 1080, 60
SCREEN = (1206, 2622)              # the simulator's screen, pixels (3 per point)
PHONE_H = 980                      # the screen as shown
PHONE_W = round(PHONE_H * SCREEN[0] / SCREEN[1] / 2) * 2
PHONE_X, PHONE_Y = 1180, (H - PHONE_H) // 2
MINT = (99, 230, 226)
INK = (236, 240, 242)
DIM = (150, 160, 168)
BG = (10, 13, 16)
FONT = "/System/Library/Fonts/SFNSRounded.ttf"
CHORDY = "[Chordy](/kˈɔɹdi/)"     # how to say it


# MARK: storyboard

@dataclass
class Shot:
    start: tuple[str, float]       # (mark, seconds after it)
    end: tuple[str, float]
    speed: float = 1               # >1 plays faster; 0 means "fit into `fit` seconds"
    fit: float = 0
    vo: str = ""                   # narration starting with this shot
    caption: tuple[str, str] | None = None   # (headline, line) from this shot on
    hold: float = 0                # freeze the last frame this long


SHOTS = [
    Shot(("list", -0.8), ("add", 0.4), hold=0.6,
         caption=("Chordy", "Lyrics and chords that follow along as you sing."),
         vo=f"This is {CHORDY}: lyrics and chords that follow along as you sing."),
    Shot(("add", 0.4), ("search", 0.6),
         caption=("Add any song", "Search by name. Claude, on your Mac, finds a chord sheet and converts it."),
         vo="Add any song by name. Claude, running on your Mac, searches the web for chord sheets."),
    Shot(("search", 0.6), ("results", 0), speed=0, fit=2.2),
    Shot(("results", 0.5), ("adding", 0.8),
         vo="Pick one, and a few moments later, it's in your library."),
    Shot(("adding", 0.8), ("added", 0.2), speed=0, fit=2.2),
    Shot(("added", 0.9), ("keys", 0),
         caption=("Your key, your chords", "One tap moves the song to the key that fits the chords you love to play."),
         vo="But it's in E. That means B, C sharp minor, G sharp minor: barre chords everywhere."),
    Shot(("keys", -0.3), ("heart", -0.1),
         vo="So tap the key button, then the heart."),
    Shot(("heart", -0.1), ("closeKeys", 1.0),
         vo="It moves the whole song to the key that best fits your favorite chords. C, G, A minor, F. Much better."),
    Shot(("sing", -0.3), ("sing", 17),
         caption=("Hands-free", "It listens as you sing, follows every word, and scrolls for you."),
         vo="Now just start singing. It listens right on your phone, follows along word by word, "
            "and scrolls the page for you, so your hands stay on the strings."),
    Shot(("chord", -0.6), ("guitar", 1.0),
         caption=("Every chord, explained", "Charts for guitar and ukulele, a tap away."),
         vo="Tap any chord to see how to play it. Here's G on guitar... and on ukulele."),
    Shot(("favorites", -0.3), ("explore", 1.4),
         caption=("Make it yours", "Heart the chords you love. Build your own fingerings."),
         vo="Your favorite chords live here, and the explorer finds new ones."),
    Shot(("maj7", -0.4), ("love", 1.0),
         vo="Heart a chord to keep it."),
    Shot(("custom", -0.2), ("custom", 0.6)),
    Shot(("build", -0.4), ("end", 0.3),
         vo="Or build your own fingering. Tap the notes you want, and it shows which ones the chord still needs."),
    Shot(("end", 0.3), ("end", 3.6),
         vo="There it is, with the rest of your favorites."),
]
OUTRO = 3.2
OUTRO_VO = f"{CHORDY}. Just sing."


# MARK: inputs

def marks() -> dict[str, list[tuple[float, float | None, float | None]]]:
    lines = [l.split() for l in (OUT / "marks.txt").read_text().splitlines() if l.strip()]
    t0 = float(lines[0][1])
    out: dict[str, list] = {}
    for parts in lines[1:]:
        name, t = parts[0], float(parts[1]) - t0
        x, y = (float(parts[2]), float(parts[3])) if len(parts) >= 4 else (None, None)
        out.setdefault(name, []).append((t, x, y))
    return out


def at(m, ref: tuple[str, float]) -> float:
    return m[ref[0]][0][0] + ref[1]


def speak(text: str) -> tuple[Path, float]:
    """A narration line as a WAV, cached by its text and voice."""
    vo = OUT / "vo"
    vo.mkdir(exist_ok=True)
    path = vo / (hashlib.sha1(f"{VOICE}|{text}".encode()).hexdigest()[:12] + ".wav")
    if not path.exists():
        code = (
            "import sys, numpy as np, soundfile as sf\n"
            "from kokoro import KPipeline\n"
            "p = KPipeline(lang_code='a', repo_id='hexgrad/Kokoro-82M')\n"
            "a = np.concatenate([r.audio.numpy() for r in p(sys.argv[1], voice=sys.argv[2], speed=1.0)])\n"
            "sf.write(sys.argv[3], a, 24000)\n"
        )
        subprocess.run([KOKORO, "-c", code, text, VOICE, str(path)], check=True,
                       env={**os.environ, "HF_HUB_OFFLINE": "1"}, stderr=subprocess.DEVNULL)
    dur = float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                                         "-of", "csv=p=0", str(path)]))
    return path, dur


# MARK: pictures

def font(size: int, weight: str = "Bold") -> ImageFont.FreeTypeFont:
    f = ImageFont.truetype(FONT, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def wrap(draw: ImageDraw.ImageDraw, text: str, f, width: int) -> list[str]:
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=f) <= width or not line:
            line = trial
        else:
            lines.append(line)
            line = word
    return lines + [line]


def background(path: Path):
    img = Image.new("RGB", (W, H), BG)
    glow = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(glow)
    cx, cy = PHONE_X + PHONE_W // 2, H // 2
    d.ellipse((cx - 520, cy - 520, cx + 520, cy + 520), fill=(18, 70, 72))
    d.ellipse((-300, H - 260, 700, H + 500), fill=(30, 24, 58))
    glow = glow.filter(ImageFilter.GaussianBlur(220))
    img = Image.blend(img, glow, 1.0)
    # The phone's body behind the screen, and its shadow.
    shadow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(shadow).rounded_rectangle(
        (PHONE_X - 14, PHONE_Y - 14 + 24, PHONE_X + PHONE_W + 14, PHONE_Y + PHONE_H + 14 + 24), 74, fill=170)
    shadow = shadow.filter(ImageFilter.GaussianBlur(30))
    img.paste((0, 0, 0), (0, 0), shadow)
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((PHONE_X - 14, PHONE_Y - 14, PHONE_X + PHONE_W + 14, PHONE_Y + PHONE_H + 14), 74,
                        fill=(28, 31, 35), outline=(70, 76, 82), width=3)
    img.save(path)


def screen_mask(path: Path):
    m = Image.new("L", (PHONE_W, PHONE_H), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, PHONE_W - 1, PHONE_H - 1), 60, fill=255)
    m.save(path)


def caption(path: Path, title: str, line: str):
    img = Image.new("RGBA", (980, 600), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    big, small = font(96, "Bold"), font(42, "Medium")
    d.rounded_rectangle((0, 0, 72, 10), 5, fill=MINT)
    y = 40
    for l in wrap(d, title, big, 960):
        d.text((0, y), l, font=big, fill=INK)
        y += 112
    y += 18
    for l in wrap(d, line, small, 860):
        d.text((0, y), l, font=small, fill=DIM)
        y += 58
    img.save(path)


def badge(path: Path, text: str):
    f = font(30, "Bold")
    w = int(ImageDraw.Draw(Image.new("RGBA", (1, 1))).textlength(text, font=f)) + 48
    img = Image.new("RGBA", (w, 56), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((0, 0, w - 1, 55), 28, fill=(*MINT, 235))
    d.text((24, 10), text, font=f, fill=BG)
    img.save(path)


def tap_dot(path: Path):
    r = 30
    img = Image.new("RGBA", (2 * r + 8, 2 * r + 8), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse((4, 4, 4 + 2 * r, 4 + 2 * r), fill=(255, 255, 255, 90), outline=(255, 255, 255, 200), width=3)
    img.save(path)


def end_card(path: Path):
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    icon = Image.open(ROOT / "App/Assets.xcassets/AppIcon.appiconset/icon.png").convert("RGBA").resize((260, 260))
    m = Image.new("L", icon.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, 259, 259), 58, fill=255)
    img.paste(icon, ((W - 260) // 2, 260), m)
    d = ImageDraw.Draw(img)
    for text, f, y, fill in [("Chordy", font(120, "Bold"), 560, INK), ("Just sing.", font(52, "Medium"), 720, MINT)]:
        d.text(((W - d.textlength(text, font=f)) / 2, y), text, font=f, fill=fill)
    img.save(path)


# MARK: screenshots

# README screenshots: (file, mark, seconds after it, caption under it).
SCREENSHOTS = [
    ("library", "added", 1.5, "Your songs"),
    ("add-song", "results", 1.5, "Add any song by name"),
    ("key", "heart", 1.2, "One tap to your favorite chords"),
    ("singing", "sing", 11, "Scrolls along as you sing"),
    ("chord", "chord", 2.0, "Tap a chord to see how to play it"),
    ("ukulele", "ukulele", 2.0, "Guitar or ukulele"),
    ("favorites", "end", 1.5, "Your favorite chords"),
    ("build", "end", -1.5, "Build your own fingerings"),
]


def screenshots(m, out: Path):
    """Frames from the recording, each with its caption drawn under it, so
    they're all one size and line up in the README whatever the caption."""
    out.mkdir(parents=True, exist_ok=True)
    w, h, strip = 603, 1311, 84
    for name, mark, offset, text in SCREENSHOTS:
        t = at(m, (mark, offset))
        frame = OUT / "work" / f"shot-{name}.png"
        # The recording only has frames where the screen changed: fill them in
        # before picking the moment, or the next change gets picked instead.
        run(["-ss", f"{max(t - 20, 0):.2f}", "-i", str(OUT / "raw.mov"), "-vf",
             f"fps={FPS},trim=start={min(t, 20):.2f},scale={w}:-1:flags=lanczos", "-frames:v", "1", str(frame)])
        img = Image.new("RGBA", (w, h + strip), (0, 0, 0, 0))
        mask = Image.new("L", (w, h), 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), 40, fill=255)
        img.paste(Image.open(frame).convert("RGB"), (0, 0), mask)
        d = ImageDraw.Draw(img)
        f = font(36, "Semibold")
        y = h + 26
        for line in wrap(d, text, f, w - 40):
            d.text(((w - d.textlength(line, font=f)) / 2, y), line, font=f, fill=(128, 136, 144))
            y += 46
        img.save(out / f"{name}.png", optimize=True)


# MARK: cutting

def run(args: list[str]):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args], check=True)


def main():
    m = marks()
    work = OUT / "work"
    work.mkdir(exist_ok=True)
    background(work / "bg.png")
    screen_mask(work / "mask.png")
    tap_dot(work / "tap.png")
    end_card(work / "end.png")
    screenshots(m, ROOT / "docs/screenshots")

    # The shots on the edit's timeline.
    timeline, t = [], 0.0
    for s in SHOTS:
        a, b = at(m, s.start), at(m, s.end)
        speed = (b - a) / s.fit if s.speed == 0 else s.speed
        length = (b - a) / speed + s.hold
        timeline.append((s, a, b, speed, t, length))
        t += length
    total = t + OUTRO

    # Narration, checked so no line runs into the next.
    voice = []
    for s, a, b, speed, start, length in timeline:
        if s.vo:
            path, dur = speak(s.vo)
            voice.append((start + 0.25, path, dur, s.vo))
    path, dur = speak(OUTRO_VO)
    voice.append((total - OUTRO + 0.4, path, dur, OUTRO_VO))
    for (s1, _, d1, text), (s2, _, _, _) in zip(voice, voice[1:] + [(total, None, 0, "")]):
        room = s2 - s1
        flag = "  <-- TOO LONG" if d1 > room - 0.2 else ""
        print(f"{s1:6.1f}s  {d1:4.1f}s of {room:4.1f}s  {text[:60]}{flag}")

    # 1. The screen, scaled, with a dot where each tap lands.
    sx = PHONE_W / SCREEN[0] * 3
    taps = [(t0, x * sx, y * sx) for ms in m.values() for (t0, x, y) in ms if x is not None]
    g = [f"[0:v]fps={FPS},scale={PHONE_W}:{PHONE_H}:flags=lanczos,setsar=1[v0]",
         f"[1:v]split={len(taps)}" + "".join(f"[t{i}]" for i in range(len(taps)))]
    for i, (t0, x, y) in enumerate(taps):
        g.append(f"[v{i}][t{i}]overlay={x - 34:.0f}:{y - 34:.0f}:shortest=1:"
                 f"enable='between(t,{t0 + 0.05:.2f},{t0 + 0.45:.2f})'[v{i + 1}]")
    run(["-i", str(OUT / "raw.mov"), "-loop", "1", "-i", str(work / "tap.png"), "-filter_complex", ";".join(g),
         "-map", f"[v{len(taps)}]", "-shortest", "-c:v", "libx264", "-preset", "veryfast", "-crf", "14", "-r", str(FPS),
         str(work / "screen.mp4")])

    # 2. The shots, cut and timed, end to end.
    g, names = [], []
    for i, (s, a, b, speed, start, length) in enumerate(timeline):
        f = f"[0:v]trim={a:.3f}:{b:.3f},setpts=(PTS-STARTPTS)/{speed:.4f},fps={FPS}"
        if s.hold:
            f += f",tpad=stop_mode=clone:stop_duration={s.hold}"
        g.append(f + f"[s{i}]")
        names.append(f"[s{i}]")
    g.append("".join(names) + f"concat=n={len(names)}:v=1:a=0,tpad=stop_mode=clone:stop_duration={OUTRO}[out]")
    run(["-i", str(work / "screen.mp4"), "-filter_complex", ";".join(g), "-map", "[out]",
         "-c:v", "libx264", "-preset", "veryfast", "-crf", "14", str(work / "phone.mp4")])

    # 3. The frame: background, phone, captions, speed badges, end card; and the narration.
    inputs = ["-loop", "1", "-i", str(work / "bg.png"), "-i", str(work / "phone.mp4"),
              "-loop", "1", "-i", str(work / "mask.png")]
    g = [f"[0:v]trim=duration={total:.3f},fps={FPS}[bg]",
         "[1:v][2:v]alphamerge[ph]",
         f"[bg][ph]overlay={PHONE_X}:{PHONE_Y}:shortest=1[f0]"]
    n, k = 3, 0
    # Captions: each from its shot until the next caption, faded.
    caps = [(start, s.caption) for s, a, b, speed, start, length in timeline if s.caption]
    for i, (start, (title, line)) in enumerate(caps):
        end = caps[i + 1][0] if i + 1 < len(caps) else total - OUTRO
        p = work / f"cap{i}.png"
        caption(p, title, line)
        inputs += ["-loop", "1", "-t", f"{end - start:.3f}", "-i", str(p)]
        g.append(f"[{n}:v]format=rgba,fade=in:st=0:d=0.35:alpha=1,fade=out:st={end - start - 0.35:.3f}:d=0.35:alpha=1,"
                 f"setpts=PTS-STARTPTS+{start:.3f}/TB[c{i}]")
        g.append(f"[f{k}][c{i}]overlay=150:300:eof_action=pass[f{k + 1}]")
        n, k = n + 1, k + 1
    for s, a, b, speed, start, length in timeline:
        if speed > 1.5:
            p = work / f"badge{round(speed)}.png"
            badge(p, f"▶▶  {round(speed)}× speed")
            inputs += ["-loop", "1", "-t", f"{length:.3f}", "-i", str(p)]
            g.append(f"[{n}:v]format=rgba,setpts=PTS-STARTPTS+{start:.3f}/TB[b{n}]")
            g.append(f"[f{k}][b{n}]overlay={PHONE_X + PHONE_W // 2}-w/2:{PHONE_Y + PHONE_H - 120}:eof_action=pass[f{k + 1}]")
            n, k = n + 1, k + 1
    # The end card over a darkened frame.
    inputs += ["-loop", "1", "-t", f"{OUTRO:.3f}", "-i", str(work / "end.png")]
    g.append(f"color=c=0x0A0D10:s={W}x{H}:d={OUTRO:.3f}:r={FPS},format=rgba[dk]")
    g.append(f"[{n}:v]format=rgba[ec]")
    g.append(f"[dk][ec]overlay=0:0,fade=in:st=0:d=0.6:alpha=1,setpts=PTS-STARTPTS+{total - OUTRO:.3f}/TB[endc]")
    g.append(f"[f{k}][endc]overlay=0:0:eof_action=pass,format=yuv420p[video]")
    n += 1
    # Narration.
    for i, (start, path, dur, text) in enumerate(voice):
        inputs += ["-i", str(path)]
        g.append(f"[{n}:a]adelay={int(start * 1000)}:all=1[a{i}]")
        n += 1
    g.append("".join(f"[a{i}]" for i in range(len(voice))) +
             f"amix=inputs={len(voice)}:normalize=0,apad,atrim=0:{total:.3f},"
             "loudnorm=I=-16:TP=-1.5[audio]")
    final = OUT / "chordy-demo.mp4"
    run([*inputs, "-filter_complex", ";".join(g), "-map", "[video]", "-map", "[audio]",
         "-c:v", "libx264", "-preset", "slow", "-crf", "22", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
         "-c:a", "aac", "-b:a", "160k", "-t", f"{total:.3f}", str(final)])
    print(f"{final}  {total:.1f}s")

    # A silent loop of the hands-free part, for the README.
    sing = next(start for s, a, b, speed, start, length in timeline if s.start[0] == "sing")
    gif = OUT / "chordy-demo.gif"
    run(["-ss", f"{sing + 0.5:.2f}", "-t", "10", "-i", str(final), "-filter_complex",
         "fps=15,scale=900:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96:stats_mode=diff[p];"
         "[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle", str(gif)])
    print(gif)


if __name__ == "__main__":
    main()
