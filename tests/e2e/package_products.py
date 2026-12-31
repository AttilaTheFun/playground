"""Compare the checked-in Examples package with SwiftPM. Requires Swift 6.2+.

Run with the path to the Shaker CLI. Only use in a trusted checkout.
SwiftPM executes Package.swift, unlike Shaker's file browser.
"""

import argparse
import json
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("shaker", type=Path)
    shaker = parser.parse_args().shaker.resolve(strict=True)
    package = Path(__file__).resolve().parents[2] / "Examples"
    compare(shaker, package)


def compare(shaker, package):
    with tempfile.TemporaryDirectory() as scratch:
        model = json.loads(subprocess.check_output([
            "swift", "package", "--package-path", package, "--scratch-path", scratch,
            "describe", "--type", "json",
        ]))
    targets = {t["name"]: t for t in model["targets"]}
    for product in model["products"]:
        name = product["name"]
        expected = {"Package.swift"}
        pending = list(product["targets"])
        visited = set()
        while pending:
            target = targets[pending.pop()]
            if target["name"] in visited:
                continue
            visited.add(target["name"])
            pending.extend(target.get("target_dependencies", []))
            expected.update(str(Path(target["path"]) / source) for source in target["sources"]
                            if source.endswith(".swift"))
        view = json.loads(subprocess.check_output([shaker, "project", package, "--product", name]))
        if (view["product"] != name or set(view["swiftFiles"]) != expected or
                view["manifest"]["name"] != model["name"]):
            raise AssertionError((name, expected, view))
        print(name, sorted(expected))
    course = package / "Sources/Slalom/Course.swift"
    if not course.is_file():
        course = package / "Slalom/Main.swift"
    if not course.is_file():
        raise AssertionError("Missing Slalom course")
    for path in [package, course]:
        result = subprocess.run([shaker, "project", path, "--product", "Missing"], capture_output=True)
        if result.returncode == 0 or result.stdout or not result.stderr:
            raise AssertionError("Unknown product unexpectedly returned a project")


if __name__ == "__main__":
    main()
