"""Use the Linux editor and a real HTTP client on a private Xvfb display.

Run with the path to shaker_linux_application_bin. Read the two clipboard
values only on the fresh test display. Never log the bearer token.
Set SHAKER_EDITOR_TIMINGS=1 for 30 additional edits and preview round trips.
"""

import ctypes as c
import http.client
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time
import urllib.parse

import linux_editor
from desktop_stdio import DesktopClient


def verify_worker(binary, source):
    # Same invocation as the preview process, with a clean home, no display
    # and no Shaker preferences or project library. The next evaluation is warm.
    request = dict(source=source, state=[], frames=0, start=False, screen=dict(values={}))
    with tempfile.TemporaryDirectory() as root:
        process = subprocess.run(
            [binary, "game-worker"], env=dict(HOME=root, XDG_DATA_HOME=root), cwd=root,
            input=(json.dumps(request) + "\n") * 2, capture_output=True, text=True, timeout=8, check=True)
        initial, warm = [json.loads(line)["screen"]["_0"] for line in process.stdout.splitlines()]
        if any(Path(root).iterdir()) or initial["state"] != {"count": 0} or warm["compileMS"] != 0:
            raise AssertionError("Desktop worker started the editor or failed to reuse Counter")
        print("Headless worker reused Counter and left its home empty")


def exercise(home, ui, child):
    command = DesktopClient(child.args[0], home)
    command.expect_disabled()
    session = home / ".local/share/ShakerAgent/session"
    source = (Path(__file__).resolve().parents[2] / "shared/sample_sources/Counter.swift").read_text()
    verify_worker(child.args[0], source)
    os.environ["DISPLAY"] = ui.address
    os.environ["SDL_VIDEODRIVER"] = "x11"
    sdl = c.CDLL("libSDL2-2.0.so.0")
    if sdl.SDL_Init(0x20):
        raise RuntimeError("Could not initialize the test clipboard")
    try:
        sdl.SDL_GetClipboardText.restype = c.c_void_p
        sdl.SDL_free.argtypes = [c.c_void_p]

        def copy(x):
            ui.click(x, 215)
            sdl.SDL_PumpEvents()
            data = sdl.SDL_GetClipboardText()
            if not data:
                raise RuntimeError("Clipboard empty")
            try:
                return c.string_at(data).decode()
            finally:
                sdl.SDL_free(data)

        for _ in range(150):
            if child.poll() is not None:
                raise RuntimeError("Editor exited")
            if (home / ".local/share/shaker/projects.json").exists():
                break
            time.sleep(0.1)
        time.sleep(1)
        folder = home / "swift_example"
        folder.mkdir()
        swift = folder / "Main.swift"
        swift.write_text("// saved")
        ui.click(317, 112)
        ui.click(385, 249)
        ui.type(str(folder))
        ui.click(337, 282)
        time.sleep(0.5)
        ui.click(462, 300)
        ui.type("z")
        ui.click(800, 215)  # MCP Setup
        ui.click(427, 282)  # Allow Editing
        endpoint = urllib.parse.urlsplit(copy(612))
        if endpoint.hostname != "127.0.0.1" or endpoint.path != "/mcp" or not endpoint.port:
            raise AssertionError("Expected a loopback MCP endpoint")
        token = copy(720)
        if len(token) < 32:
            raise AssertionError("Missing access token")

        def rpc(method, params, *, authenticated=True, expected=None):
            client = http.client.HTTPConnection("127.0.0.1", endpoint.port, timeout=4)
            try:
                body = json.dumps(dict(id=1, jsonrpc="2.0", method=method, params=params))
                headers = {"Content-Type": "application/json"}
                if authenticated:
                    headers["Authorization"] = "Bearer " + token
                client.request("POST", "/mcp", body=body, headers=headers)
                response = client.getresponse()
                if response.status != (expected or (200 if authenticated else 401)):
                    raise AssertionError(response.status)
                if response.status == 200:
                    return json.loads(response.read())["result"]
            finally:
                client.close()

        def inspect(expected):
            result = rpc("tools/call", dict(name="inspect"))
            data = json.loads(result["content"][0]["text"])
            if data["source"] != expected or data["file"] != "Main.swift":
                raise AssertionError("Editor and MCP disagree")
            return data["revision"]

        def replace(revision, source):
            args = dict(revision=revision, source=source)
            result = rpc("tools/call", dict(name="replace_source", arguments=args))
            return not result.get("isError", False)

        rpc("initialize", dict(protocolVersion="2025-11-25"), authenticated=False)
        rpc("initialize", dict(protocolVersion="2025-11-25"))
        if [t["name"] for t in rpc("tools/list", {})["tools"]] != ["inspect", "replace_source"]:
            raise AssertionError("Editing alone unexpectedly grants execution")
        if command.start() != ["inspect", "replace_source"]:
            raise AssertionError("Unexpected tool access from stdio")
        if session.stat().st_mode & 0o777 != 0o600 or session.parent.stat().st_mode & 0o777 != 0o700:
            raise AssertionError("Live editing credentials are not private")
        stale = inspect("// savedz")
        ui.click(450, 310)
        ui.type("b")
        if replace(stale, "// stale") or not replace(inspect("// savedzb"), "// live agent edit"):
            raise AssertionError("Wrong revision accepted")
        inspect("// live agent edit")
        ui.click(335, 215)
        inspect("// savedzb")
        ui.click(335, 215)
        inspect("// saved")
        ui.click(390, 215)
        ui.click(390, 215)
        inspect("// live agent edit")
        if swift.read_text() != "// saved":
            raise AssertionError("Agent wrote to disk")
        ui.click(843, 752)
        if swift.read_text() != "// live agent edit":
            raise AssertionError("Human save failed")

        def wait_for_idle():
            deadline = time.monotonic() + 6
            while time.monotonic() < deadline:
                reply = command.rpc("tools/call", dict(name="inspect"))
                if reply.get("isError") and "No active document" in reply["content"][0]["text"]:
                    return
                time.sleep(0.15)
            raise AssertionError("Document remained available after leaving it")

        prior = inspect("// live agent edit")
        ui.click(340, 145)  # close the file, keeping the app-wide grant
        wait_for_idle()
        other = home / "swift_other"
        other.mkdir()
        swift = other / "Main.swift"
        swift.write_text("// live agent edit")
        ui.click(317, 112)
        ui.click(385, 249)
        ui.type(str(other))
        ui.click(337, 282)
        time.sleep(0.6)
        if not session.exists() or replace(prior, "// for the previous file"):
            raise AssertionError("A new document inherited a stale edit")
        latest = inspect("// live agent edit")
        seen = command.rpc("tools/call", dict(name="inspect"))
        if latest == prior or json.loads(seen["content"][0]["text"])["revision"] != latest:
            raise AssertionError("Desktop transport lost the foreground document")
        print("One STDIO and HTTP connection followed two identically named files via idle")
        ui.click(817, 215)

        def closed():
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                try:
                    rpc("ping", {})
                except ConnectionRefusedError:
                    return
                except (ConnectionResetError, http.client.RemoteDisconnected):
                    pass
                time.sleep(0.15)
            raise AssertionError("Listener remained open")

        closed()
        if session.exists():
            raise AssertionError("Credentials left after Disconnect")
        print("Live edits, stale rejection, undo, redo, save and disconnect passed")
        ui.click(800, 215)
        ui.click(603, 282)  # Allow Editing & Preview
        endpoint = urllib.parse.urlsplit(copy(612))
        if endpoint.hostname != "127.0.0.1" or endpoint.path != "/mcp" or not endpoint.port:
            raise AssertionError("Expected a new loopback MCP endpoint")
        rpc("ping", {}, expected=401)
        token = copy(720)
        rpc("initialize", dict(protocolVersion="2025-11-25"))
        if [t["name"] for t in rpc("tools/list", {})["tools"]] != ["inspect", "replace_source", "run", "tap"]:
            raise AssertionError("Missing shared preview")

        command.expect_revoked()
        if command.start() != ["inspect", "replace_source", "run", "tap"]:
            raise AssertionError("Desktop tools missing")
        # Use the same GUI draft over stdio for the full interaction below.
        http_rpc = rpc
        rpc = command.rpc
        print("STDIO and HTTP see the same draft, old process revoked")

        def tool(name, **args):
            result = rpc("tools/call", dict(name=name, arguments=args))
            if result.get("isError"):
                raise AssertionError(result["content"][0]["text"])
            return json.loads(result["content"][0]["text"])

        def check(count):
            active = tool("inspect")["active"]
            if active["screen"]["state"]["count"] != count:
                raise AssertionError("Shared counter state was lost")
            return dict(preview=active["preview"], id=active["screen"]["buttons"][0]["id"])

        initial = tool("replace_source", revision=inspect("// live agent edit"), source=source)
        zero = tool("run", revision=initial["revision"])
        print(f"Fresh Counter compile {zero['screen']['compileMS']:.3f} ms")
        old = check(0)
        ui.click(590, 367)  # visible FTLS button, human tap
        if not rpc("tools/call", dict(name="tap", arguments=old)).get("isError"):
            raise AssertionError("Old button token accepted")
        tool("tap", **check(1))
        check(2)
        changed = source.replace("+= 1", "+= 3")
        tool("replace_source", revision=initial["revision"], match="count += 1", source="count += 3")
        ui.click(471, 215)  # FTLS Preview in the desktop editor
        check(2)
        failure = tool("replace_source", revision=inspect(changed), source="import SwiftUI\nfunc broken(")
        if not rpc("tools/call", dict(name="run", arguments={"revision": failure["revision"]})).get("isError"):
            raise AssertionError("Broken draft ran")
        tool("tap", **check(2))
        check(5)
        ui.click(335, 215)  # Undo the broken draft
        tool("run", revision=inspect(changed))
        ui.click(590, 367)
        check(8)
        if swift.read_text() != "// live agent edit":
            raise AssertionError("Preview wrote the draft to disk")
        print("Shared Counter 0 → 1 → 2 → 2 → 5 → 8, including failed build and undo")
        if os.environ.get("SHAKER_EDITOR_TIMINGS") == "1":
            # From the client sending an edit until it has the new screen.
            # This does not measure display scanout or time spent generating code.
            revision = inspect(changed)
            timings = []
            for step in range(4, 34):
                old, new = f"count += {step - 1}", f"count += {step}"
                start = time.perf_counter_ns()
                revision = tool("replace_source", revision=revision, match=old, source=new)["revision"]
                response = tool("run", revision=revision)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                if response["revision"] != revision or response["screen"]["state"]["count"] != 8:
                    raise AssertionError("Unexpected draft or state during timed edits")
                timings.append((response["screen"]["compileMS"], elapsed))
            tool("tap", **check(8))
            check(41)
            print("30 edit samples in ms (compile, client round trip)", json.dumps(timings))
            for key, samples in zip(["FTLS", "Edit and run"], zip(*timings)):
                print(f"{key} median {statistics.median(samples):.3f} ms, p95 {sorted(samples)[28]:.3f} ms")
        if token.encode() in swift.read_bytes() or token in str(command.args):
            raise AssertionError("Credential leaked")
        rpc = http_rpc
        swift.write_text("// external change")
        wait_for_idle()
        if replace(initial["revision"], "// must fail"):
            raise AssertionError("Conflicting file remained editable")
        rpc("ping", {})
        child.terminate()
        child.wait(timeout=5)
        closed()
        command.expect_revoked()
        command.expect_disabled()
        if swift.read_text() != "// external change":
            raise AssertionError("External edit lost")
        print("Conflict detached the file, quitting Shaker revoked the entire session")
    finally:
        command.close()
        sdl.SDL_Quit()


if __name__ == "__main__":
    linux_editor.main(exercise)
