#!/usr/bin/env python3
"""Side-by-side screenshots of the apps two models made in the agent eval.

    python3 evals/agent/gallery/make_gallery.py [left-results.json right-results.json]

Exports each app from the results files as a mini-app (with sample data for the
ones that start empty), runs the host app in the booted simulator with
--gallery (it opens each one and screenshots it, empty and seeded), then
composes one PNG per prompt plus an overview (compose.swift). Needs the host
app built for the simulator (/tmp/host-dd, see Apps/Host/README.md).
"""
import json, os, re, shutil, subprocess, sys, time, uuid
from datetime import date, datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(HERE, "..", "results")
LEFT = "claude-opus-5-5-2026-12-14T233842Z.json"
RIGHT = "deepseek_deepseek-v4.1-flash-2026-12-14T233443Z.json"
WORK = "/tmp/gadgat-gallery"
APP = "/tmp/host-dd/Build/Products/Debug-iphonesimulator/Host.app"
BUNDLE = "at.gadg.app"

def iso(days, hour=12):
    d = datetime.now(timezone.utc).replace(hour=hour, minute=0, second=0, microsecond=0) + timedelta(days=days)
    return d.strftime("%Y-%m-%dT%H:%M:%S.000Z")

def day(days):
    return (date.today() + timedelta(days=days)).isoformat()

def uid():
    return str(uuid.uuid4())

TODOS = [("Buy groceries", False), ("Call the dentist", False), ("Water the plants", True), ("Finish the report", False)]
EXPENSES = [(12.5, "Food", "Lunch", 0), (45.0, "Transport", "Train pass", -1), (89.99, "Shopping", "Shoes", -2),
            (120.0, "Bills", "Electricity", -4), (18.0, "Fun", "Cinema", -6)]
EVENTS = [("Mom's birthday", 9), ("Summer vacation", 58), ("Concert", 23)]

def habit_days(n):
    return [day(-i) for i in range(n)]

# localStorage (key → JSON string) per model and prompt, in each app's own shape.
def seeds(side):
    opus = side == "left"
    s = {}
    s["todo"] = {"tasks": [{"id": uid(), "title": t, "done": d} for t, d in TODOS]}
    if opus:
        s["habit-streaks"] = {"habitLog": {"water": habit_days(6), "reading": habit_days(3), "exercise": habit_days(1)[1:] + [day(-2)]}}
        s["expenses"] = {"expenses": {"state": {"expenses": [
            {"id": uid(), "amount": a, "category": c, "note": n, "date": iso(o)} for a, c, n, o in EXPENSES]}, "version": 0}}
        s["countdown"] = {"events": [{"id": uid(), "name": n, "date": iso(d)} for n, d in EVENTS]}
    else:
        log = {}
        for habit, n in [("water", 6), ("reading", 3)]:
            for d in habit_days(n): log[f"{habit}:{d}"] = True
        log[f"exercise:{day(-1)}"] = True
        s["habit-streaks"] = {"habits": log}
        s["expenses"] = {"expenses-v1": {"state": {"expenses": [
            {"id": uid(), "title": n, "amount": a, "categoryId": c.lower(), "date": iso(o)} for a, c, n, o in EXPENSES]}, "version": 0}}
        colors = ["pink", "orange", "purple"]
        symbols = ["gift.fill", "sun.max.fill", "music.note"]
        s["countdown"] = {"countdowns": [{"id": uid(), "title": n, "date": iso(d), "color": colors[i], "symbol": symbols[i]}
                                         for i, (n, d) in enumerate(EVENTS)]}
    return {k: {key: json.dumps(v) for key, v in kv.items()} for k, kv in s.items()}

def export(results, side, out):
    meta = []
    seed = seeds(side)
    for r in results["results"]:
        name = f"{r['id']}-{side}"
        folder = os.path.join(out, name)
        os.makedirs(os.path.join(folder, "source"))
        for path, text in r["files"].items():
            target = os.path.join(folder, "source", path)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            open(target, "w").write(text)
        hosts = sorted(set(re.findall(r"https://([a-z0-9.-]+)", "\n".join(r["files"].values()))))
        manifest = {"id": f"eval.{side}.{r['id']}", "name": r["id"], "main": "App.tsx", "network": hosts,
                    "icon": {"symbol": "app", "color": "blue"}}
        json.dump(manifest, open(os.path.join(folder, "manifest.json"), "w"), indent=2)
        if r["id"] in seed:
            json.dump(seed[r["id"]], open(os.path.join(folder, "seed.json"), "w"))
        meta.append({"id": r["id"], "side": side, "cost": r["cost"], "calls": r["steps"], "passed": r["passed"]})
    return meta

def sh(*args, **kw):
    return subprocess.run(args, check=True, capture_output=True, text=True, **kw).stdout.strip()

def main():
    left, right = (sys.argv[1:3] if len(sys.argv) >= 3 else (os.path.join(RESULTS, LEFT), os.path.join(RESULTS, RIGHT)))
    L, R = json.load(open(left)), json.load(open(right))
    shutil.rmtree(WORK, ignore_errors=True)
    apps = os.path.join(WORK, "gallery")
    os.makedirs(apps)
    meta = export(L, "left", apps) + export(R, "right", apps)
    prompts = {p["id"]: p["prompt"] for p in json.load(open(os.path.join(HERE, "..", "prompts.json")))}
    info = {"left": L["model"]["name"], "right": R["model"]["name"], "apps": meta, "prompts": prompts}
    json.dump(info, open(os.path.join(WORK, "info.json"), "w"), indent=1)

    # Run the host app in the booted simulator.
    sh("xcrun", "simctl", "ui", "booted", "appearance", "light")
    subprocess.run(["xcrun", "simctl", "terminate", "booted", BUNDLE], capture_output=True)
    sh("xcrun", "simctl", "install", "booted", APP)
    data = sh("xcrun", "simctl", "get_app_container", "booted", BUNDLE, "data")
    docs = os.path.join(data, "Documents")
    shutil.rmtree(os.path.join(docs, "gallery"), ignore_errors=True)
    shutil.copytree(apps, os.path.join(docs, "gallery"))
    log = os.path.join(docs, "host.log")
    if os.path.exists(log): os.remove(log)
    sh("xcrun", "simctl", "launch", "booted", BUNDLE, "--gallery")
    deadline = time.time() + 600
    while time.time() < deadline:
        time.sleep(3)
        if os.path.exists(log) and "gallery: done" in open(log).read(): break
    print(open(log).read())
    shots = os.path.join(WORK, "shots")
    shutil.copytree(os.path.join(docs, "gallery-shots"), shots)

    out = os.path.join(HERE, "out")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    subprocess.run(["swift", os.path.join(HERE, "compose.swift"), os.path.join(WORK, "info.json"), shots, out], check=True)
    print(out)

if __name__ == "__main__":
    main()
