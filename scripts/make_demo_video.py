#!/usr/bin/env python3
"""Post-production for the demo video (run by scripts/record_demo.sh; can be
re-run alone after editing captions or cards: python3 scripts/make_demo_video.py).

Reads Demo/raw.mp4 (screen recording), Demo/record_start.txt (when it
started), Demo/timeline.json (when each shot started, from the UI test) and
Demo/config/demo_script.json (captions, cards, sizes). Writes:
  Demo/SimpleLedger_demo.mp4   final video (intro card + captioned app + outro card)
  Demo/SimpleLedger_demo.gif   the AI part, looping, for the README
  Demo/poster.png              the AI result moment, as the cover
  Demo/captions.srt            the captions, for editing elsewhere
Needs ffmpeg (brew install ffmpeg). No audio is added."""
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEMO = ROOT / "Demo"
WORK = DEMO / ".work"
FADE = 0.4  # seconds of each cross-fade between card and app
FPS = 30
FONT = "Helvetica Neue"


def run(args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode != 0:
        sys.stderr.write(result.stderr[-3000:])
        sys.exit(f"ffmpeg step failed: {' '.join(str(a) for a in args[:6])} …")
    return result.stdout


def probe_size(path):
    out = run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
               "-of", "json", str(path)])
    stream = json.loads(out)["streams"][0]
    return stream["width"], stream["height"]


def ass_time(seconds):
    seconds = max(0.0, seconds)
    h = int(seconds // 3600)
    m = int(seconds % 3600 // 60)
    s = seconds % 60
    return f"{h}:{m:02d}:{s:05.2f}"


def srt_time(seconds):
    ms = int(round(max(0.0, seconds) * 1000))
    return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}"


def ass_header(width, height, styles):
    lines = ["[Script Info]", "ScriptType: v4.00+", f"PlayResX: {width}", f"PlayResY: {height}",
             "WrapStyle: 0", "ScaledBorderAndShadow: yes", "", "[V4+ Styles]",
             "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, "
             "Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, "
             "Alignment, MarginL, MarginR, MarginV, Encoding"]
    lines += styles
    lines += ["", "[Events]", "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"]
    return "\n".join(lines) + "\n"


def ass_escape(text):
    return text.replace("\\", "\\\\").replace("{", "(").replace("}", ")")


def filter_path(path):
    # Paths inside an ffmpeg filter argument need ':' and '\'' escaped.
    return str(path).replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")


def make_card(path, width, height, seconds, lines, color):
    """A plain card: dark background, centred white text (first line large)."""
    ass = WORK / (path.stem + ".ass")
    big, small = round(width * 0.095), round(width * 0.042)
    styles = [
        f"Style: Title,{FONT},{big},&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,1,0,0,0,100,100,0,0,1,0,0,5,60,60,0,1",
        f"Style: Line,{FONT},{small},&H00E6E6E6,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,5,60,60,0,1",
    ]
    events = []
    gap = round(small * 1.9)
    total = big + gap * (len(lines) - 1)
    y = height / 2 - total / 2 + big / 2
    for index, text in enumerate(lines):
        style = "Title" if index == 0 else "Line"
        events.append(f"Dialogue: 0,{ass_time(0)},{ass_time(seconds + 1)},{style},,0,0,0,,"
                      f"{{\\an5\\pos({width // 2},{round(y)})}}{ass_escape(text)}")
        y += big * 0.75 + small * 0.5 + 20 if index == 0 else gap
    ass.write_text(ass_header(width, height, styles) + "\n".join(events) + "\n", encoding="utf-8")
    run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"color=c={color}:s={width}x{height}:r={FPS}:d={seconds}",
         "-vf", f"subtitles='{filter_path(ass)}',format=yuv420p", "-c:v", "libx264", "-crf", "18", "-preset", "fast",
         str(path)])


def main():
    config = json.loads((DEMO / "config" / "demo_script.json").read_text(encoding="utf-8"))
    marks = json.loads((DEMO / "timeline.json").read_text(encoding="utf-8"))
    record_start = float((DEMO / "record_start.txt").read_text().strip())
    raw = DEMO / "raw.mp4"
    WORK.mkdir(exist_ok=True)

    raw_w, raw_h = probe_size(raw)
    width = int(config["video"]["width"]) // 2 * 2
    height = round(raw_h * width / raw_w / 2) * 2

    # 1. Trim to the test's own shots (no launch or teardown time).
    starts = [m["start"] - record_start for m in marks]
    trim_from = max(0.0, starts[0] - 0.25)
    trim_to = starts[-1] + 0.3
    body_len = trim_to - trim_from
    shots = [(m, s - trim_from, (starts[i + 1] - trim_from)) for i, (m, s) in enumerate(zip(marks, starts))
             if m["id"] != "end"]

    # 2. Captions on the app part.
    cap = config.get("captions", {})
    font_size = round(width * cap.get("fontScale", 0.04))
    margin_v = round(height * cap.get("bottomPercent", 0.8) / 100)
    style = (f"Style: Caption,{FONT},{font_size},&H00FFFFFF,&H00FFFFFF,&H4D000000,&H00000000,1,0,0,0,100,100,0,0,"
             f"3,{round(font_size * 0.38)},0,2,{round(width * 0.06)},{round(width * 0.06)},{margin_v},1")
    events = [f"Dialogue: 0,{ass_time(a)},{ass_time(b - 0.05)},Caption,,0,0,0,,{{\\fad(150,150)}}{ass_escape(m['caption'])}"
              for m, a, b in shots if m["caption"]]
    captions_ass = WORK / "captions.ass"
    captions_ass.write_text(ass_header(width, height, [style]) + "\n".join(events) + "\n", encoding="utf-8")

    body = WORK / "body.mp4"
    run(["ffmpeg", "-y", "-v", "error", "-i", str(raw), "-vf",
         f"trim=start={trim_from:.3f}:end={trim_to:.3f},setpts=PTS-STARTPTS,fps={FPS},"
         f"scale={width}:{height}:flags=lanczos,subtitles='{filter_path(captions_ass)}',format=yuv420p",
         "-an", "-c:v", "libx264", "-crf", "16", "-preset", "fast", str(body)])

    # 3. Intro and outro cards, joined with short fades.
    intro, outro = config["introCard"], config["outroCard"]
    intro_len, outro_len = float(intro["seconds"]), float(outro["seconds"])
    color = config.get("cardColor", "0x111827")
    make_card(WORK / "intro.mp4", width, height, intro_len, [intro["title"], intro["subtitle"]], color)
    make_card(WORK / "outro.mp4", width, height, outro_len, outro["lines"], color)
    body_offset = intro_len - FADE
    total = intro_len + body_len + outro_len - 2 * FADE
    joined = (f"[0:v][1:v]xfade=transition=fade:duration={FADE}:offset={intro_len - FADE:.3f}[a];"
              f"[a][2:v]xfade=transition=fade:duration={FADE}:offset={body_offset + body_len - FADE:.3f},"
              f"fade=t=in:st=0:d=0.3,fade=t=out:st={total - 0.4:.3f}:d=0.4[v]")
    final = DEMO / "SimpleLedger_demo.mp4"
    max_bytes = float(config["video"].get("maxMegabytes", 10)) * 1024 * 1024

    def encode(rate_args):
        run(["ffmpeg", "-y", "-v", "error", "-i", str(WORK / "intro.mp4"), "-i", str(body), "-i", str(WORK / "outro.mp4"),
             "-filter_complex", joined, "-map", "[v]", "-an", "-c:v", "libx264", "-preset", "slow", "-profile:v", "high",
             "-pix_fmt", "yuv420p", "-movflags", "+faststart", *rate_args, str(final)])

    encode(["-crf", "23"])
    if final.stat().st_size > max_bytes:
        kbps = int(max_bytes * 8 * 0.93 / total / 1000)
        encode(["-b:v", f"{kbps}k", "-maxrate", f"{int(kbps * 1.5)}k", "-bufsize", f"{kbps * 2}k"])

    # 4. Captions file, on the final video's clock.
    srt = []
    for index, (m, a, b) in enumerate([s for s in shots if s[0]["caption"]], start=1):
        srt += [str(index), f"{srt_time(body_offset + a)} --> {srt_time(body_offset + b - 0.05)}", m["caption"], ""]
    (DEMO / "captions.srt").write_text("\n".join(srt), encoding="utf-8")

    # 5. GIF of the AI part.
    gif_cfg = config.get("gif", {})
    times = {m["id"]: (a, b) for m, a, b in shots}
    gif_from = body_offset + times[gif_cfg.get("fromShot", "ai-type")][0]
    gif_to = body_offset + times[gif_cfg.get("toShot", "ai-confirm")][1]
    gif = DEMO / "SimpleLedger_demo.gif"
    for gif_w, gif_fps in [(int(gif_cfg.get("width", 360)), int(gif_cfg.get("fps", 12))), (320, 10), (280, 8)]:
        run(["ffmpeg", "-y", "-v", "error", "-ss", f"{gif_from:.3f}", "-t", f"{gif_to - gif_from:.3f}", "-i", str(final),
             "-filter_complex", f"fps={gif_fps},scale={gif_w}:-2:flags=lanczos,split[a][b];"
             f"[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4",
             "-loop", "0", str(gif)])
        if gif.stat().st_size <= 5 * 1024 * 1024:
            break

    # 6. Poster: the AI result card, full resolution, no caption.
    poster_mark = next((m for m, _, _ in shots if m.get("poster")), shots[0][0])
    poster_hold = next((s["holdSeconds"] for s in config["shots"] if s["id"] == poster_mark["id"]), 2)
    poster_at = poster_mark["start"] - record_start + min(1.2, poster_hold * 0.6)
    run(["ffmpeg", "-y", "-v", "error", "-ss", f"{poster_at:.3f}", "-i", str(raw), "-frames:v", "1", str(DEMO / "poster.png")])

    print(f"\nDone. Video length {total:.1f} s.")
    for path in [final, gif, DEMO / "poster.png", DEMO / "captions.srt"]:
        print(f"  {path}  ({path.stat().st_size / 1024 / 1024:.1f} MB)")


if __name__ == "__main__":
    os.chdir(ROOT)
    main()
