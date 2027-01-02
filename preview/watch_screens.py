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
sdk = subprocess.check_output(["xcrun", "--sdk", "watchsimulator", "--show-sdk-version"], text=True).strip()
runtime = next(r for r in info["runtimes"] if r.get("isAvailable") and r["name"] == "watchOS " + sdk)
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

sim("bootstatus", watch, "-b", limit=320)
sim("install", watch, str(app), limit=95)
bundle = "com.wuyi.dshwatch.watchkitapp"
probe = Path(sim("get_app_container", watch, bundle, "data")) / "tmp/chat-viewport.json"
bottom = probe.with_name("chat-last-line.txt")
phase = probe.with_name("chat-phase.txt")
stage = probe.with_name("chat-stage.txt")
delivery = probe.with_name("chat-delivery.txt")
delivery.unlink(missing_ok=True)
measured = {}
modes = ("history", "tail", "focus", "voice", "jump", "stay", "stream", "draft", "long", "longJump", "snapshot",
         "desk", "delivery", "finder", "picker", "tools", "inbox", "options", "message",
         "work", "goal", "timeline", "queue", "legacy")
for mode in modes:
    probe.unlink(missing_ok=True)
    bottom.unlink(missing_ok=True)
    phase.unlink(missing_ok=True)
    launch = dict(os.environ, SIMCTL_CHILD_SAMPLE_PAGE=mode)
    print(mode, sim("launch", "--terminate-running-process", watch, bundle,
                    "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", env=launch), flush=True)
    # Synchronize with fixture completion, not the launch speed of the runner.
    deadline = time.monotonic() + 30
    while not phase.exists() or phase.read_text() != mode:
        if time.monotonic() > deadline:
            last = stage.read_text() if mode == "delivery" and stage.exists() else "no stage"
            raise TimeoutError(f"Sample did not complete: {mode} ({last})")
        time.sleep(0.25)
    if mode == "delivery":
        assert delivery.read_text() == "passed"
        print("Watch delivery: native queue/steer, stale selection and draft preservation passed", flush=True)
    time.sleep(0.8)
    sim("io", watch, "screenshot", str(out / (mode + ".png")))
    if probe.exists():
        measured[mode] = json.loads(probe.read_text())
        if bottom.exists():
            measured[mode]["lastLine"] = float(bottom.read_text())
        print(mode, measured[mode], flush=True)
sim("shutdown", watch)
for mode in modes:
    assert (out / (mode + ".png")).stat().st_size > 9000, mode
(out / "viewports.json").write_text(json.dumps(measured, indent=2))
for mode in ("tail", "jump", "stream", "draft", "long", "longJump", "snapshot"):
    v = measured[mode]
    assert v["gap"] <= 4 and v["follows"], (mode, v)
    # Independently check the physical position of the end of the last row.
    # A lazy extent estimate alone can falsely report a zero gap.
    assert 40 <= v["height"] - v["lastLine"] <= 58, (mode, v)
for mode in ("history", "focus", "voice", "stay"):
    assert measured[mode]["gap"] > 12 and not measured[mode]["follows"], (mode, measured[mode])
assert abs(measured["stay"]["offset"] - measured["history"]["offset"]) < 2
assert measured["stay"]["content"] > measured["history"]["content"]
assert measured["stream"]["content"] > measured["tail"]["content"]
