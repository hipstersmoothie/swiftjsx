#!/usr/bin/env python3
"""Side-by-side screenshots of the apps two models made in the agent eval.

    python3 evals/agent/gallery/make_gallery.py [left-results.json right-results.json]

Exports each app from the results files as a mini-app (its own manifest, and
sample records in its own data types for the ones that start empty), runs the host app in the booted simulator with
--gallery (it opens each one and screenshots it, empty and seeded), then
composes one PNG per prompt plus an overview (compose.swift). Needs the host
app built for the simulator (/tmp/host-dd, see Apps/Host/README.md).
"""
import json, os, re, shutil, subprocess, sys, time, uuid
from datetime import date, datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(HERE, "..", "results")
LEFT = "claude-opus-5-5-2026-12-15T054947Z.json"
RIGHT = "deepseek_deepseek-v4.1-flash-2026-12-15T054403Z.json"
WORK = "/tmp/gadgat-gallery"
APP = "/tmp/host-dd/Build/Products/Debug-iphonesimulator/Host.app"
BUNDLE = "at.gadg.app"

def iso(days, hour=12):
    # Noon (local time) `days` from today, in UTC.
    d = (datetime.now().astimezone().replace(hour=hour, minute=0, second=0, microsecond=0) + timedelta(days=days)).astimezone(timezone.utc)
    return d.strftime("%Y-%m-%dT%H:%M:%S.000Z")

def day(days):
    return (date.today() + timedelta(days=days)).isoformat()

def uid():
    return str(uuid.uuid4())

TODOS = [("Buy groceries", False), ("Call the dentist", False), ("Water the plants", True), ("Finish the report", False)]
EXPENSES = [(12.5, "Food", "Lunch", 0), (45.0, "Transport", "Train pass", -1), (89.99, "Shopping", "Shoes", -2),
            (120.0, "Bills", "Electricity", -4), (18.0, "Fun", "Cinema", -6)]
EVENTS = [("Mom's birthday", 9), ("Summer vacation", 58), ("Concert", 23)]

HABITS = [("water", 6), ("reading", 3), ("exercise", 1)]

def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")

def default(schema):
    t = schema.get("type")
    if t == "string": return now_iso() if schema.get("format") == "datetime" else ""
    if t == "integer": return schema.get("minimum", 0)
    if t == "boolean": return False
    if t == "array": return []
    if t == "object": return {}
    return None

def complete(value, schema):
    """`value` plus defaults for required fields it lacks, minus fields the type doesn't have."""
    props = schema.get("properties", {})
    out = {k: v for k, v in value.items() if k in props and v is not None}
    for k in schema.get("required", []):
        if k not in out: out[k] = default(props.get(k, {}))
    return out

def find_type(data, *need):
    """The record type whose properties include all of `need` (each a name or a tuple of alternatives)."""
    for name, schema in data.items():
        props = schema.get("properties", {})
        picked = {}
        for n in need:
            options = n if isinstance(n, tuple) else (n,)
            hit = next((o for o in options if o in props), None)
            if hit is None: break
            picked[options[0]] = hit
        else:
            return name, schema, picked
    return None, None, None

def categories(source):
    """The app's own categories: [(id or name, name)]."""
    found = re.findall(r'\{\s*id:\s*"([^"]+)",\s*name:\s*"([^"]+)"', source)
    if found: return found
    return [(n, n) for n in re.findall(r'\{\s*name:\s*"([^"]+)"', source)]

def category_value(ours, theirs):
    for value, name in theirs:
        if name.lower() == ours.lower(): return value
    if ours == "Food":
        for value, name in theirs:
            if name.lower() in ("dining", "groceries", "food & drink", "restaurants"): return value
    return theirs[-1][0] if theirs else ours

# Records (useCollection) for the apps that start empty, in each app's own types:
# { type: [{ id?, value }] }, or None when its types don't fit the sample.
def seed_records(pid, manifest, source):
    data = manifest.get("data") or {}
    if pid == "todo":
        name, schema, f = find_type(data, ("title", "name", "text"), ("done", "completed", "isDone"))
        if not name: return None
        return {name: [{"value": complete({f["title"]: t, f["done"]: d, "createdAt": iso(-i)}, schema)} for i, (t, d) in enumerate(TODOS)]}
    if pid == "expenses":
        name, schema, f = find_type(data, ("amountCents", "cents", "amount"), "category")
        if not name: return None
        theirs = categories(source)
        cents = f["amountCents"] in ("amountCents", "cents") or schema["properties"][f["amountCents"]].get("type") == "integer"
        return {name: [{"value": complete({f["amountCents"]: round(a * 100) if cents else a, "category": category_value(c, theirs),
                                           "note": n, "title": n, "date": iso(o)}, schema)} for a, c, n, o in EXPENSES]}
    if pid == "countdown":
        name, schema, f = find_type(data, ("name", "title"), ("date", "when", "target"))
        if not name: return None
        return {name: [{"value": complete({f["name"]: n, f["date"]: iso(d), "createdAt": now_iso()}, schema)} for n, d in EVENTS]}
    if pid == "habit-streaks":
        name, schema, f = find_type(data, ("habit", "habitId"), ("day", "date"))
        if not name: return None
        sep = "-" if "${habit}-${" in source else ":" if "${habit}:${" in source else None
        out = []
        for habit, n in HABITS:
            for d in [day(-i) for i in range(n)] if habit != "exercise" else [day(-1)]:
                record = {"value": complete({f["habit"]: habit, f["day"]: d}, schema)}
                if sep: record["id"] = f"{habit}{sep}{d}"
                out.append(record)
        return {name: out}
    return None

def export(results, side, out):
    meta = []
    for r in results["results"]:
        name = f"{r['id']}-{side}"
        folder = os.path.join(out, name)
        os.makedirs(os.path.join(folder, "source"))
        files = {k: v for k, v in r["files"].items() if k != "manifest.json"}
        for path, text in files.items():
            target = os.path.join(folder, "source", path)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            open(target, "w").write(text)
        source = "\n".join(files.values())
        # The app's own manifest (its data types, lexicons, hosts) when the run saved it.
        manifest = json.loads(r["files"]["manifest.json"]) if "manifest.json" in r["files"] else {
            "network": sorted(set(re.findall(r"https://([a-z0-9.-]+)", source))), "icon": {"symbol": "app", "color": "blue"}}
        manifest.update({"id": f"eval.{side}.{r['id']}", "name": r["id"], "main": manifest.get("main", "App.tsx")})
        json.dump(manifest, open(os.path.join(folder, "manifest.json"), "w"), indent=2)
        records = seed_records(r["id"], manifest, source)
        if records:
            json.dump(records, open(os.path.join(folder, "seed-data.json"), "w"))
        elif r["id"] in ("todo", "expenses", "countdown", "habit-streaks"):
            print(f"{name}: its data types don't fit the sample, so no seeded screenshot")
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
