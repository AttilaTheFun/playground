"""Check a trusted Linux build's installed Examples package against SwiftPM.

Run with the desktop binary and the CLI path, in that order. Only use a
trusted build as SwiftPM executes the generated manifest.
"""

from pathlib import Path
import sys
import time

import linux_editor
import package_products


def exercise(home, ui, child):
    package = home / ".local/share/shaker/BundledProjects/Examples"
    for _ in range(150):
        if child.poll() is not None:
            raise RuntimeError(f"Shaker exited with {child.returncode}")
        if (package / "Package.swift").exists():
            break
        time.sleep(0.1)
    manifest = (package / "Package.swift").read_text()
    if 'path: ".."' in manifest or 'url: "https://github.com/AttilaTheFun/shaker.git"' not in manifest:
        raise AssertionError("Installed Examples still needs a parent checkout")
    checkout = Path(__file__).resolve().parents[2] / "Examples"
    sources = {checkout / "Slalom/Main.swift": package / "Sources/Slalom/Course.swift"}
    for target in ["Slalom", "ReadingRoom"]:
        for source in (checkout / target / "Sources").rglob("*.swift"):
            sources[source] = package / "Sources" / target / source.name
        for source in (checkout / target / "Tests").rglob("*.swift"):
            sources[source] = package / source.relative_to(checkout / target)
    for source, installed in sources.items():
        if source.read_bytes() != installed.read_bytes():
            raise AssertionError(f"Installed example differs from {source}")
    package_products.compare(cli, package)


if __name__ == "__main__":
    cli = Path(sys.argv.pop()).resolve(strict=True)
    linux_editor.main(exercise)
