#!/usr/bin/env python3
"""Add opt-in scene-authoring modules to an existing browser toolchain."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path

MODULES = ("ShakerGeometry", "ShakerMaterials", "ShakerScene", "ShakerAnimation",
           "ShakerDocument", "ShakerExamples", "Furniture", "Physics", "Destruction")


def stage(sdk: Path, toolchain: Path):
    base = json.loads((toolchain / "manifest.json").read_text())
    manifest = json.loads((sdk / "manifest.json").read_text())
    bundle = bytearray()
    files = []
    archives = []

    def add(path, dest):
        data = (sdk / path).read_bytes()
        files.append(dict(path=dest, offset=len(bundle), size=len(data)))
        bundle.extend(data)

    for name in MODULES:
        module = "modules/" + name + ".swiftmodule"
        add(module, "sdk/" + module)
        archive, = [p for p in manifest["archives"] if p.endswith("_lib" + name + ".a")]
        dest = "sdk/lib/scene_" + name + ".a"
        archives.append(dest)
        add(archive, dest)

    # No SwiftUI, network or app-service imports for a scene.
    for name in ("Foundation", "FoundationEssentials", "CoreGraphics", "Combine", "Dispatch"):
        archive, = [p for p in base["sdk"]["archives"] if p.endswith("_lib" + name + ".a")]
        archives.append(archive)

    name = "scene-" + hashlib.sha256(bundle).hexdigest()[:20] + ".bin.gz"
    (toolchain / name).write_bytes(gzip.compress(bytes(bundle), compresslevel=6, mtime=0))
    info = dict(toolchain=base["version"], bundle=name, files=files, archives=archives)
    (toolchain / "scene-sdk.json").write_text(json.dumps(info, indent=2) + "\n")


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("sdk", type=Path)
    args.add_argument("toolchain", type=Path)
    opts = args.parse_args()
    stage(opts.sdk, opts.toolchain)
