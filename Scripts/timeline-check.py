"""Drive the real Mac feed against the in-memory screenshot organization."""
import argparse
import math
import os
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--cycles", type=int, default=2)
parser.add_argument("--window", default="1100x900")
parser.add_argument("--trace", type=Path, help="check an existing trace instead of launching")
args = parser.parse_args()
if args.cycles < 1:
    parser.error("cycles must be positive")

trace = args.trace or Path(".build/timeline.log")
if not args.trace:
    trace.parent.mkdir(exist_ok=True)
    build = ["xcodebuild", "-project", "Zephyr.xcodeproj", "-scheme", "Zephyr",
             "-destination", "platform=macOS", "-configuration", "Debug", "CODE_SIGNING_ALLOWED=NO"]
    subprocess.run(build + ["-quiet", "build"], check=True)
    settings = subprocess.check_output(build + ["-showBuildSettings"], text=True)
    products = next(line.split(" = ", 1)[1] for line in settings.splitlines()
                    if line.strip().startswith("BUILT_PRODUCTS_DIR = "))
    app = Path(products) / "Zephyr.app/Contents/MacOS/Zephyr"
    with trace.open("w") as output:
        subprocess.run([app, "-ScreenshotMode", "YES", "-ScreenshotView", "topic",
                        "-ScreenshotWindow", args.window, "-TimelineCycles", str(args.cycles)],
                       env={**os.environ, "ZEPHYR_TIMELINE_TRACE": "1"},
                       stdout=output, stderr=subprocess.STDOUT, check=True,
                       timeout=30 + 6 * args.cycles)

runs = {}
lines = trace.read_text().splitlines()
for line in lines:
    if not line.startswith("timeline "):
        continue
    _, key, _, event, *fields = line.split()
    if event == "BEGIN":
        runs[key] = {}
    if key in runs:
        runs[key][event] = dict(field.split("=", 1) for field in fields if "=" in field)

failed = len(runs) != 2 * args.cycles or "timeline-check complete" not in lines
for index, (key, events) in enumerate(runs.items()):
    try:
        delta = float(events["ANIMATE"]["snapshotY"]) - float(events["BEGIN"]["sourceY"])
        handoff = float(events["HANDOFF"]["dy"])
        drift = float(events["STOP"]["peakPostRevealDrift"])
        summaries = int(events["SUMMARY"]["count"])
        ok = (events["STOP"]["reason"] == "elapsed" and events["END"]["reason"] == "reveal"
              and (summaries > 0) == (index % 2 == 1)
              and "SETTLED" in events and "TIMEOUT" not in events
              and all(math.isfinite(v) and abs(v) <= 2 for v in (delta, handoff, drift)))
        print(f"{key}: summaries {summaries}, anchor {delta:+.2f}, handoff {handoff:+.2f}, drift {drift:.2f} pt",
              "PASS" if ok else "FAIL")
        failed |= not ok
    except (KeyError, ValueError) as error:
        print(f"{key}: incomplete transition: {error}")
        failed = True
print(f"{len(runs)}/{2 * args.cycles} transitions; trace: {trace}")
raise SystemExit(int(failed))
