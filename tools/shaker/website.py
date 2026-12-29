"""Pack a trusted Shaker player and a local scene with Python's standard library."""
import argparse
import json
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", type=Path)
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--player", type=Path, default=Path(__file__).with_name("player.zip"))
    parser.add_argument("--frame", choices=["fit", "portrait", "landscape"], default="fit")
    parser.add_argument("--tap", choices=["focus", "play", "reset"], default="play")
    parser.add_argument("--sound", action="store_true")
    args = parser.parse_args()
    if args.scene.stat().st_size > 64 * 1024 * 1024:
        parser.error("scene too large")
    source = json.loads(args.scene.read_bytes())
    if source.get("version") != 1 or not isinstance(source.get("scene"), dict):
        parser.error("expected a version 1 Shaker document")
    document = {"version": 1, "sources": {}, "scene": source["scene"]}
    if source.get("animation") is not None:
        document["animation"] = source["animation"]
    scene = dict(document=document, framing=args.frame, tap=args.tap, sound=args.sound)
    data = json.dumps(scene, allow_nan=False, separators=(",", ":")).encode()
    if len(data) > 64 * 1024 * 1024:
        parser.error("scene too large")
    # Copy the matching trusted player verbatim. Never unpack a supplied ZIP.
    with ZipFile(args.player) as player:
        if "index.html" not in player.namelist() or "scene.json" in player.namelist():
            parser.error("expected a fresh player.zip")
    with args.output.open("xb") as out:
        out.write(args.player.read_bytes())
    with ZipFile(args.output, "a") as package:
        package.writestr("scene.json", data, compress_type=ZIP_DEFLATED)
    print(json.dumps({"output": str(args.output), "scene": document["scene"].get("name")}))

if __name__ == "__main__":
    main()
