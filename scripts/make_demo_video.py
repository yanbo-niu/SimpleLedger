#!/usr/bin/env python3
"""Post-production for the demo video (run by scripts/record_demo.sh; can be
re-run alone after editing captions or cards: python3 scripts/make_demo_video.py).

Reads Demo/raw.mp4 (screen recording, with the demo timecode strip on top),
Demo/timeline.json (when each shot started, from the UI test) and
Demo/config/demo_script.json (captions, cards, sizes). Writes:
  Demo/SimpleLedger_demo.mp4   final video (intro card + captioned app + outro card), 30 fps, size-limited
  Demo/SimpleLedger_demo_60fps.mp4  the same at 60 fps and 1080 wide, no size limit (YouTube, LinkedIn)
  Demo/SimpleLedger_demo.gif   the AI part, looping, for the README
  Demo/poster.png              the AI result moment, as the cover
  Demo/captions.srt            the captions, for editing elsewhere
Needs ffmpeg (brew install ffmpeg). Text is drawn by scripts/render_demo_text.swift
with the system font, because Homebrew's ffmpeg has no text drawing. No audio."""
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEMO = ROOT / "Demo"
WORK = DEMO / ".work"
FADE = 0.4  # seconds of each cross-fade between card and app
CAPTION_FADE = 0.15
CUT_FADE = 0.25  # seconds of the fade where a back-home move was cut
FPS = 30
STRIP_PX = 14  # rows cropped off the top: the timecode strip (3 pt)


def run(args):
    result = subprocess.run([str(a) for a in args], capture_output=True, text=True)
    if result.returncode != 0:
        sys.stderr.write(result.stderr[-3000:])
        sys.exit(f"Step failed: {' '.join(str(a) for a in args[:4])} …")
    return result.stdout


def probe_size(path):
    out = run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
               "-of", "json", path])
    stream = json.loads(out)["streams"][0]
    return stream["width"], stream["height"]


def frame_times(raw):
    """Each frame's own timestamp, in the order the decoder hands frames out.
    (The simulator recorder sometimes gives two frames the same timestamp;
    ffmpeg's own timing then derails, so frames are placed by these values.)"""
    out = run(["ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "frame=pts_time",
               "-of", "csv=p=0", raw])
    return [float(line.split(",")[0]) for line in out.split() if line.strip()]


def read_timecode(raw):
    """Per frame (same order), the time shown by the app's demo timecode strip
    (DemoTimecode.swift): lower 32 bits of Unix milliseconds."""
    data = subprocess.run(["ffmpeg", "-v", "error", "-i", str(raw), "-fps_mode", "passthrough", "-vf",
                           "crop=iw:3:0:2,scale=32:1:flags=area,format=gray", "-f", "rawvideo", "-"],
                          capture_output=True, check=True).stdout
    codes = []
    for i in range(0, len(data) - 31, 32):
        value = 0
        for byte in data[i:i + 32]:
            value = value << 1 | (1 if byte >= 128 else 0)
        codes.append(value)
    return codes


class Clock:
    """Maps the test's clock to recording time using the frames whose strip
    was read. Each answer is a median over nearby frames, so a misread frame
    cannot move a shot."""

    def __init__(self, times, codes, first_epoch, last_epoch):
        self.base = (int(first_epoch * 1000) - 120_000) & 0xFFFFFFFF
        span = int((last_epoch - first_epoch) * 1000) + 240_000
        self.points = []  # (recording time, recording time - test time)
        for t, code in zip(times, codes):
            rel = (code - self.base) % 2**32
            if rel <= span:
                self.points.append((t, t - rel / 1000))
        if len(self.points) < len(codes) * 0.3:
            sys.exit("Could not read the timecode strip in Demo/raw.mp4 (was the app built from this version?).")
        self.median = sorted(o for _, o in self.points)[len(self.points) // 2]

    def at(self, epoch_seconds):
        rel = ((int(epoch_seconds * 1000) - self.base) % 2**32) / 1000
        guess = rel + self.median
        near = sorted(o for t, o in self.points if abs(t - guess) <= 3) or [self.median]
        return max(0.0, rel + near[len(near) // 2])


def make_clean(raw, times, start, end, size, crop, path, fps):
    """A constant-frame-rate copy of the recording from `start` to `end`
    (recording time), cropped and scaled: frames are read in order and each
    output frame shows the latest frame whose own timestamp has passed."""
    width, height = size
    frame_bytes = width * height * 3 // 2
    decoder = subprocess.Popen(["ffmpeg", "-v", "error", "-i", str(raw), "-fps_mode", "passthrough", "-vf",
                                f"{crop},scale={width}:{height}:flags=lanczos,format=yuv420p",
                                "-f", "rawvideo", "-"], stdout=subprocess.PIPE)
    encoder = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "yuv420p",
                                "-s", f"{width}x{height}", "-r", str(fps), "-i", "-", "-c:v", "libx264",
                                "-crf", "14", "-preset", "veryfast", "-pix_fmt", "yuv420p", str(path)],
                               stdin=subprocess.PIPE)

    def read():
        data = decoder.stdout.read(frame_bytes)
        return data if len(data) == frame_bytes else None

    index, current, upcoming = -1, None, read()
    count = round((end - start) * fps)
    for k in range(count):
        t = start + k / fps
        while upcoming is not None and index + 1 < len(times) and times[index + 1] <= t:
            current, index, upcoming = upcoming, index + 1, read()
        encoder.stdin.write(current if current is not None else upcoming)
    encoder.stdin.close()
    decoder.stdout.close()
    decoder.kill()
    if encoder.wait() != 0:
        sys.exit("Making the clean copy of the recording failed.")


def srt_time(seconds):
    ms = int(round(max(0.0, seconds) * 1000))
    return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}"


def main():
    config = json.loads((DEMO / "config" / "demo_script.json").read_text(encoding="utf-8"))
    marks = json.loads((DEMO / "timeline.json").read_text(encoding="utf-8"))
    raw = DEMO / "raw.mp4"
    WORK.mkdir(exist_ok=True)

    raw_w, raw_h = probe_size(raw)
    crop = f"crop={raw_w}:{raw_h - STRIP_PX}:0:{STRIP_PX}"

    # 0. Find each shot in the recording by the app's timecode strip, then
    #    make a clean constant-frame-rate copy around the shots.
    times = frame_times(raw)
    codes = read_timecode(raw)
    clock = Clock(times, codes, marks[0]["start"], marks[-1]["start"])
    clean_from = max(0.0, clock.at(marks[0]["start"]) - 0.5)
    clean_to = clock.at(marks[-1]["start"]) + 0.5
    starts = [clock.at(m["start"]) - clean_from for m in marks]
    segments = [(m, starts[i], starts[i + 1]) for i, m in enumerate(marks) if m["id"] != "end"]
    runs = []  # [raw start, raw end, [(mark, raw start, raw end)]]
    previous_cut = True
    for m, a, b in segments:
        if m.get("cut"):
            previous_cut = True
            continue
        if previous_cut:
            runs.append([a, b, []])
        runs[-1][1] = b
        runs[-1][2].append((m, a, b))
        previous_cut = False
    runs[0][0] = max(0.0, runs[0][0] - 0.25)
    runs[-1][1] += 0.3
    shots = []  # (mark, body start, body end)
    run_offsets = []
    offset = 0.0
    for raw_from, raw_to, members in runs:
        run_offsets.append(offset)
        for m, a, b in members:
            shots.append((m, offset + a - raw_from, offset + b - raw_from))
        offset += raw_to - raw_from - CUT_FADE
    body_len = offset + CUT_FADE
    # A caption ends where the next shot starts (runs overlap during a fade).
    shots = [(m, a, min(b, shots[i + 1][1]) if i + 1 < len(shots) else b) for i, (m, a, b) in enumerate(shots)]
    captioned = [(m, a, b) for m, a, b in shots if m["caption"]]

    video = config["video"]
    common = dict(raw=raw, times=times, crop=crop, raw_size=(raw_w, raw_h), clean_span=(clean_from, clean_to),
                  runs=runs, run_offsets=run_offsets, body_len=body_len, captioned=captioned, config=config)
    # The small version (size limit, GIF made from it) and the high-frame-rate one.
    final, body_offset, total = render(**common, fps=FPS, width=int(video["width"]),
                                       final=DEMO / "SimpleLedger_demo.mp4",
                                       max_bytes=float(video.get("maxMegabytes", 10)) * 1024 * 1024, crf=23)
    high = video.get("high")
    high_final = None
    if high:
        high_final, _, _ = render(**common, fps=int(high.get("fps", 60)), width=int(high.get("width", 1080)),
                                  final=DEMO / "SimpleLedger_demo_60fps.mp4", max_bytes=None,
                                  crf=int(high.get("crf", 18)))

    # 5. Captions file, on the final video's clock.
    srt = []
    for index, (m, a, b) in enumerate(captioned, start=1):
        srt += [str(index), f"{srt_time(body_offset + a)} --> {srt_time(body_offset + b - 0.05)}", m["caption"], ""]
    (DEMO / "captions.srt").write_text("\n".join(srt), encoding="utf-8")

    # 6. GIF of the AI part.
    gif_cfg = config.get("gif", {})
    shot_times = {m["id"]: (a, b) for m, a, b in shots}
    gif_from = body_offset + shot_times[gif_cfg.get("fromShot", "ai-type")][0]
    gif_to = body_offset + shot_times[gif_cfg.get("toShot", "ai-confirm")][1]
    gif = DEMO / "SimpleLedger_demo.gif"
    gif_speed = float(gif_cfg.get("speed", 1.0))
    for gif_w, gif_fps in [(int(gif_cfg.get("width", 360)), int(gif_cfg.get("fps", 12))), (320, 10), (280, 8)]:
        run(["ffmpeg", "-y", "-v", "error", "-ss", f"{gif_from:.3f}", "-t", f"{gif_to - gif_from:.3f}", "-i", final,
             "-filter_complex", f"setpts=PTS/{gif_speed},fps={gif_fps},scale={gif_w}:-2:flags=lanczos,split[a][b];"
             f"[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4",
             "-loop", "0", gif])
        if gif.stat().st_size <= 5 * 1024 * 1024:
            break

    # 7. Poster: the AI result card, full resolution, no caption.
    poster_mark = next((m for m, _, _ in shots if m.get("poster")), shots[0][0])
    poster_hold = next((s["holdSeconds"] for s in config["shots"] if s["id"] == poster_mark["id"]), 2)
    poster_at = clock.at(poster_mark["start"]) + min(1.2, poster_hold * 0.6)
    poster_frame = next((i for i, t in enumerate(times) if t >= poster_at), len(times) - 1)
    run(["ffmpeg", "-y", "-v", "error", "-i", raw, "-fps_mode", "passthrough", "-vf",
         f"select=eq(n\\,{poster_frame}),{crop}", "-frames:v", "1", DEMO / "poster.png"])

    print(f"\nDone. Video length {total:.1f} s.")
    for path in [final, high_final, gif, DEMO / "poster.png", DEMO / "captions.srt"]:
        if path:
            print(f"  {path}  ({path.stat().st_size / 1024 / 1024:.1f} MB)")

def render(raw, times, crop, raw_size, clean_span, runs, run_offsets, body_len, captioned, config,
           fps, width, final, max_bytes, crf):
    """One finished video: clean copy, captions and cards at this width and frame rate."""
    raw_w, raw_h = raw_size
    width = width // 2 * 2
    height = round((raw_h - STRIP_PX) * width / raw_w / 2) * 2
    tag = f"{width}x{fps}"
    clean = WORK / f"clean-{tag}.mp4"
    make_clean(raw, times, clean_span[0], clean_span[1], (width, height), crop, clean, fps)

    # 2. Text images: one per caption, plus the two cards.
    cap = config.get("captions", {})
    font_size = round(width * cap.get("fontScale", 0.04))
    strip_h = round(font_size * 2.2) // 2 * 2
    caption_y = height - round(height * cap.get("bottomPercent", 0.8) / 100) - strip_h
    card_font = round(width * 0.105)
    color = config.get("cardColor", "0x111827")
    intro, outro = config["introCard"], config["outroCard"]
    spec = [{"file": str(WORK / f"caption{i}-{tag}.png"), "kind": "caption", "width": width, "height": strip_h,
             "lines": [m["caption"]], "fontSize": font_size} for i, (m, _, _) in enumerate(captioned)]
    spec += [{"file": str(WORK / f"intro-{tag}.png"), "kind": "card", "width": width, "height": height,
              "lines": [intro["title"], intro["subtitle"]], "fontSize": card_font, "background": color},
             {"file": str(WORK / f"outro-{tag}.png"), "kind": "card", "width": width, "height": height,
              "lines": outro["lines"], "fontSize": card_font, "background": color}]
    (WORK / f"text-{tag}.json").write_text(json.dumps(spec), encoding="utf-8")
    run(["xcrun", "swift", ROOT / "scripts" / "render_demo_text.swift", WORK / f"text-{tag}.json"])

    # 3. App part: the runs joined, then captions laid over with short fades.
    inputs = ["-i", clean]
    chain = []
    for k, (raw_from, raw_to, _) in enumerate(runs):
        chain.append(f"[0:v]trim=start={raw_from:.3f}:end={raw_to:.3f},setpts=PTS-STARTPTS,"
                     f"format=yuv420p,settb=1/{fps}[r{k}]")
    joined_runs = "r0"
    for k in range(1, len(runs)):
        chain.append(f"[{joined_runs}][r{k}]xfade=transition=fade:duration={CUT_FADE}:"
                     f"offset={run_offsets[k]:.3f}[j{k}]")
        joined_runs = f"j{k}"
    chain.append(f"[{joined_runs}]null[v0]")
    for i, (_, a, b) in enumerate(captioned):
        length = max(0.4, b - a - 0.05)
        inputs += ["-loop", "1", "-framerate", str(fps), "-t", f"{length:.3f}", "-i", WORK / f"caption{i}-{tag}.png"]
        chain.append(f"[{i + 1}:v]format=rgba,fade=t=in:st=0:d={CAPTION_FADE}:alpha=1,"
                     f"fade=t=out:st={length - CAPTION_FADE:.3f}:d={CAPTION_FADE}:alpha=1,"
                     f"setpts=PTS-STARTPTS+{a:.3f}/TB[c{i}]")
        chain.append(f"[v{i}][c{i}]overlay=x=0:y={caption_y}:eof_action=pass[v{i + 1}]")
    body = WORK / f"body-{tag}.mp4"
    run(["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", ";".join(chain),
         "-map", f"[v{len(captioned)}]", "-an", "-c:v", "libx264", "-crf", "16", "-preset", "fast",
         "-pix_fmt", "yuv420p", body])

    # 4. Intro and outro cards, joined with short fades.
    intro_len, outro_len = float(intro["seconds"]), float(outro["seconds"])
    for name, seconds in [("intro", intro_len), ("outro", outro_len)]:
        run(["ffmpeg", "-y", "-v", "error", "-loop", "1", "-framerate", str(fps), "-t", f"{seconds}",
             "-i", WORK / f"{name}-{tag}.png", "-vf", "format=yuv420p", "-c:v", "libx264", "-crf", "16",
             "-preset", "fast", WORK / f"{name}-{tag}.mp4"])
    body_offset = intro_len - FADE
    total = intro_len + body_len + outro_len - 2 * FADE
    joined = (f"[0:v][1:v]xfade=transition=fade:duration={FADE}:offset={intro_len - FADE:.3f}[a];"
              f"[a][2:v]xfade=transition=fade:duration={FADE}:offset={body_offset + body_len - FADE:.3f},"
              f"fade=t=in:st=0:d=0.3,fade=t=out:st={total - 0.4:.3f}:d=0.4[v]")

    def encode(rate_args):
        run(["ffmpeg", "-y", "-v", "error", "-i", WORK / f"intro-{tag}.mp4", "-i", body, "-i", WORK / f"outro-{tag}.mp4",
             "-filter_complex", joined, "-map", "[v]", "-an", "-c:v", "libx264", "-preset", "slow",
             "-profile:v", "high", "-pix_fmt", "yuv420p", "-movflags", "+faststart", *rate_args, final])

    encode(["-crf", str(crf)])
    if max_bytes and final.stat().st_size > max_bytes:
        kbps = int(max_bytes * 8 * 0.93 / total / 1000)
        encode(["-b:v", f"{kbps}k", "-maxrate", f"{int(kbps * 1.5)}k", "-bufsize", f"{kbps * 2}k"])
    return final, body_offset, total

if __name__ == "__main__":
    os.chdir(ROOT)
    main()
