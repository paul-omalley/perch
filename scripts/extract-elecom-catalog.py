#!/usr/bin/env python3
"""Builds Resources/ElecomCatalog from an ELECOM Mouse Assistant app (personal use only).

    scripts/extract-elecom-catalog.py "/Applications/ELECOM Mouse Assistant.app"

Reads settings/device_setting.json (every mouse it supports: USB IDs, name, button count, wheel and
tilt, pin positions) and pulls each model's "setting" picture out of its app.asar. Output:
  Resources/ElecomCatalog/catalog.json
  Resources/ElecomCatalog/elecom-<image>.png
The pictures are ELECOM's: personal use only, and the repository must stay private.
"""
import json, os, struct, sys

app = sys.argv[1] if len(sys.argv) > 1 else "/Applications/ELECOM Mouse Assistant.app"
out = os.path.join(os.path.dirname(__file__), "..", "Resources", "ElecomCatalog")
os.makedirs(out, exist_ok=True)

settings = os.path.join(app, "Contents/Resources/settings/device_setting.json")
devices = json.load(open(settings))
asar_path = None
for root, _, names in os.walk(app):
    if "app.asar" in names:
        asar_path = os.path.join(root, "app.asar"); break
if not asar_path:
    sys.exit("app.asar not found")

f = open(asar_path, "rb")
f.read(4)
header_size = struct.unpack("<I", f.read(4))[0]
f.read(4)
json_len = struct.unpack("<I", f.read(4))[0]
header = json.loads(f.read(json_len))
base = 8 + header_size

def walk(node, path=""):
    for name, v in node.get("files", {}).items():
        p = path + "/" + name
        if "files" in v:
            yield from walk(v, p)
        else:
            yield p, v
files = dict(walk(header))

def extract(path):
    v = files.get(path)
    if not v or "offset" not in v:
        return None
    f.seek(base + int(v["offset"]))
    return f.read(int(v["size"]))

catalog, wanted = [], set()
for d in devices:
    view = d.get("view", {})
    image = view.get("image_setting")
    pins = [{"name": b["name"], "x": b["location"][0], "y": b["location"][1]} for b in view.get("button_location", [])]
    catalog.append({
        "vid": d["vid"], "pid": d["pid"], "name": d["name"], "connect": d.get("connect", ""),
        "buttons": d.get("button", 0), "wheel": d.get("wheel", True), "tilt": d.get("tilt", False),
        "image": image, "pins": pins,
    })
    if image: wanted.add(image)

got = 0
crops = {}
for image in sorted(wanted):
    data = extract(f"/resources/image/setting/{image}.png")
    if data is None:
        # Fall back to wherever the file lives.
        match = next((p for p in files if p.endswith(f"/{image}.png")), None)
        data = extract(match) if match else None
    if data:
        path = os.path.join(out, f"elecom-{image}.png")
        open(path, "wb").write(data); got += 1
        # Where the mouse actually is in the picture (the rest is transparent margin), as fractions.
        try:
            from PIL import Image
            im = Image.open(path)
            box = im.split()[-1].getbbox() if im.mode == "RGBA" else None
            if box:
                w, h = im.size
                pad = 0.04
                x0, y0 = max(0, box[0] / w - pad), max(0, box[1] / h - pad)
                x1, y1 = min(1, box[2] / w + pad), min(1, box[3] / h + pad)
                crops[image] = [round(x0, 4), round(y0, 4), round(x1 - x0, 4), round(y1 - y0, 4)]
        except ImportError:
            pass
for entry in catalog:
    if entry["image"] in crops:
        entry["crop"] = crops[entry["image"]]
json.dump(catalog, open(os.path.join(out, "catalog.json"), "w"), indent=1)
print(f"{len(catalog)} mice, {got}/{len(wanted)} pictures -> {os.path.normpath(out)}")
