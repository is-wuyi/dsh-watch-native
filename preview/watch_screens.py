"""Render a local-only chat fixture in an isolated watchOS simulator."""
import json
import os
import subprocess
import time
from pathlib import Path


def sim(*args, limit=90, env=None):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True, timeout=limit, env=env).strip()


root = Path(os.environ["RUNNER_TEMP"])
out = root / "watch-screens"
out.mkdir(exist_ok=True)
app = root / "sample-build/Build/Products/Debug-watchsimulator/DSHWatchWatch.app"
info = json.loads(sim("list", "--json"))
runtime = max((r for r in info["runtimes"] if r.get("isAvailable")
               and r["name"].startswith("watchOS 26.")),
              key=lambda r: tuple(int(s) for s in r["version"].split(".")))
kinds = {d["name"]: d["identifier"] for d in info["devicetypes"]}
watch = None
for name in ["Apple Watch Series 7 (45mm)", "Apple Watch Series 9 (45mm)",
             "Apple Watch Series 11 (46mm)", "Apple Watch SE 3 (44mm)"]:
    if name not in kinds:
        continue
    try:
        watch = sim("create", "DSH preview", kinds[name], runtime["identifier"])
        print("Preview device:", name, runtime["name"], flush=True)
        break
    except subprocess.CalledProcessError:
        continue
if not watch:
    raise RuntimeError("No supported watchOS simulator")

sim("bootstatus", watch, "-b", limit=200)
sim("install", watch, str(app), limit=95)
for mode in ("history", "tail", "focus", "voice", "jump"):
    launch = dict(os.environ, SIMCTL_CHILD_SAMPLE_PAGE=mode)
    print(mode, sim("launch", "--terminate-running-process", watch, "com.wuyi.dshwatch.watchkitapp",
                    "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", env=launch), flush=True)
    # Allow initial navigation/layout, SwiftUI edge positioning and glass to settle.
    time.sleep(6 if mode == "history" else 4)
    sim("io", watch, "screenshot", str(out / (mode + ".png")))
sim("shutdown", watch)
