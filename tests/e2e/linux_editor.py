"""Exercise Shaker's native Linux editors in a fresh home and Xvfb display.

Run with the path to shaker_linux_application beside its Bazel runfiles.
Requires Python 3, libX11, libXtst and Xvfb. Use Isomer 0.87.1 or later.
"""

import argparse
import ctypes as c
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
from contextlib import contextmanager


@contextmanager
def process(command, **kwargs):
    child = subprocess.Popen(command, **kwargs)
    try:
        yield child
    finally:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


class Input:
    def __init__(self, display):
        self.address = display
        self.x = c.CDLL("libX11.so.6")
        self.events = c.CDLL("libXtst.so.6")
        self.x.XOpenDisplay.restype = c.c_void_p
        self.display = c.c_void_p(self.x.XOpenDisplay(display.encode()))
        if not self.display:
            raise RuntimeError("Cannot open the test display")

    def click(self, x, y):
        self.events.XTestFakeMotionEvent(self.display, 0, x, y, 0)
        for pressed in (1, 0):
            self.events.XTestFakeButtonEvent(self.display, 1, pressed, 45)
        self.x.XSync(self.display, 0)
        time.sleep(0.3)

    def drag(self, x, y, end_x, end_y):
        self.events.XTestFakeMotionEvent(self.display, 0, x, y, 0)
        self.events.XTestFakeButtonEvent(self.display, 1, 1, 55)
        for step in range(1, 9):
            px = x + (end_x - x) * step // 8
            py = y + (end_y - y) * step // 8
            self.events.XTestFakeMotionEvent(self.display, 0, px, py, 75)
        self.events.XTestFakeButtonEvent(self.display, 1, 0, 50)
        self.x.XSync(self.display, 0)
        time.sleep(0.4)

    def type(self, value, control=False):
        def key(symbol, down):
            code = self.x.XKeysymToKeycode(self.display, symbol)
            if not code or not self.events.XTestFakeKeyEvent(self.display, code, down, 20):
                raise RuntimeError(f"Could not send key {symbol}")
        if control:
            key(0xffe3, 1)
        for char in value:
            # tempfile may choose underscores. XTest sends physical keys.
            if char == "_":
                key(0xffe1, 1)
            symbol = ord("-" if char == "_" else char)
            key(symbol, 1)
            key(symbol, 0)
            if char == "_":
                key(0xffe1, 0)
        if control:
            key(0xffe3, 0)
        self.x.XSync(self.display, 0)
        time.sleep(0.25)


def check(path, source):
    # Give a successful save time to finish on a slow VM. A partial write
    # or an edit to a different file must still fail.
    deadline = time.monotonic() + 4
    actual = path.read_bytes()
    while actual == source and time.monotonic() < deadline:
        time.sleep(0.1)
        actual = path.read_bytes()
    if len(actual) != len(source) + 1 or actual.replace(b"z", b"", 1) != source:
        raise AssertionError(f"{path.name}: expected {len(source)} bytes plus z, got {len(actual)}")
    print(path.name, len(source), "->", len(actual), "z at", actual.index(b"z"), flush=True)


def exercise(home, ui, child):
    projects = home / ".local/share/shaker"
    index = projects / "projects.json"
    for _ in range(150):
        if child.poll() is not None:
            raise RuntimeError(f"Shaker exited with {child.returncode}")
        if index.exists():
            break
        time.sleep(0.1)
    time.sleep(1)
    entries = json.loads(index.read_text())["projects"]
    counter = projects / next(p["id"] for p in entries if p["name"] == "Counter") / "App.swift"
    long = (b"// sample " + b"a" * 185 + b"\n") * 8 + b"// PRESERVE THIS END\n"
    emoji = b"a" * 1022 + "🧊é".encode() + long
    # Cross the old editor guard and the old host buffer independently.
    # End each generated input with a known suffix so truncation is obvious.
    def sample(size):
        end = b"// PRESERVE THIS END\n"
        row = b"// " + b"a" * 60 + b"\n"
        rows, extra = divmod(size - len(end), len(row))
        return row * rows + b" " * extra + end

    for source in (sample(1000), sample(1001), sample(1023), sample(1024),
                   long, emoji, sample(8192)):
        counter.write_bytes(source)
        ui.click(981, 112)  # Counter pencil
        ui.click(455, 285)
        ui.type("z")
        ui.click(842, 751)  # Move the cursor while waiting for autosave
        check(counter, source)
        ui.click(340, 145)  # Close

    # The native folder picker opens the only Swift file in this folder.
    folder = home / "swift_example"
    folder.mkdir()
    swift = folder / "Main.swift"
    large = sample(8192)
    swift.write_bytes(large)
    ui.click(317, 112)
    ui.click(385, 249)
    ui.type(str(folder))
    ui.click(337, 282)
    time.sleep(0.4)
    ui.click(455, 285)
    ui.type("z")
    ui.click(839, 751)
    check(swift, large)

    # A checkout can change underneath a focused editor. Read-only mode
    # must reject stale keystrokes and leave the null and suffix intact.
    ui.click(455, 285)
    embedded = b"abc\0def" + long
    swift.write_bytes(embedded)
    time.sleep(2.6)
    ui.click(455, 285)
    ui.type("z")
    ui.click(839, 751)
    if swift.read_bytes() != embedded:
        raise AssertionError("Edited a file containing a null character")
    print("Embedded null preserved in read-only mode", flush=True)
    swift.write_bytes(long)
    time.sleep(2.6)

    # The app polls every two seconds. Undo must undo the first key after
    # the external replacement without restoring the previous file.
    ui.click(455, 285)
    swift.write_bytes(emoji)
    time.sleep(2.6)
    ui.type("b")
    ui.type("z", control=True)
    ui.type("z")
    ui.click(839, 751)
    check(swift, emoji)

    ui.click(455, 285)
    ui.type("z")
    swift.write_bytes(long)
    time.sleep(2.6)
    ui.click(840, 144)  # Run disabled during conflict
    ui.click(634, 273)  # Keep My Edits as a Local Project
    if swift.read_bytes() != long:
        raise AssertionError("The conflicting save replaced the external file")
    copies = [p for p in json.loads(index.read_text())["projects"] if p["name"] == "Main (local edits)"]
    if len(copies) != 1:
        raise AssertionError("Missing local recovery copy")
    recovered = (projects / copies[0]["id"] / "App.swift").read_bytes()
    if len(recovered) != len(emoji) + 2 or recovered.replace(b"z", b"", 2) != emoji:
        raise AssertionError("The recovery copy lost an edit")
    print("Disk preserved and both edits recovered")


def main(action=exercise, *, legacy=True):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    binary = parser.parse_args().binary.absolute()
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="shaker-test-") as root:
        with process(["Xvfb", "-displayfd", "1", "-screen", "0", "1180x900x24", "-nolisten", "tcp"],
                     stdout=subprocess.PIPE) as server:
            display = ":" + str(int(server.stdout.readline()))
            ui = Input(display)
            env = dict(DISPLAY=display, HOME=root, PATH="/usr/bin:/bin", LANG="C.UTF-8",
                       XDG_DATA_HOME=root + "/.local/share", LIBGL_ALWAYS_SOFTWARE="1",
                       RUNFILES_DIR=(os.environ.get("TEST_SRCDIR") or str(binary) + ".runfiles"))
            if legacy:
                # Exercise the saved-file editor using a previous installation.
                # Starter templates are no longer copied into the project index.
                library = Path(root) / ".local/share/shaker"
                item = {"id": "D3D711DE-5195-4122-9D18-FFA403BD7A98", "name": "Counter"}
                folder = library / item["id"]
                folder.mkdir(parents=True)
                source = Path(__file__).resolve().parents[1] / "fixtures/swiftui/TapState.swift"
                (folder / "App.swift").write_text("// User edit\n" + source.read_text())
                (library / "projects.json").write_text(json.dumps({"projects": [item]}))
                env["ISO_SHAKER_OPEN_PROJECT"] = item["name"]
            try:
                with process([str(binary)], env=env, cwd=root) as app:
                    action(Path(root), ui, app)
            finally:
                ui.x.XCloseDisplay(ui.display)


if __name__ == "__main__":
    main()
