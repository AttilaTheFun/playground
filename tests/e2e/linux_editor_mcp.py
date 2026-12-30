"""Use the Linux editor and a real HTTP client on a private Xvfb display.

Run with the path to shaker_linux_application_bin. Read the two clipboard
values only on the fresh test display. Never log the bearer token.
"""

import ctypes as c
import http.client
import json
import os
import time
import urllib.parse

import linux_editor


def exercise(home, ui, child):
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
        ui.click(800, 215)  # Connect Agent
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
        print("Live edits, stale rejection, undo, redo, save and disconnect passed")
        ui.click(800, 215)
        ui.click(427, 282)
        endpoint = urllib.parse.urlsplit(copy(612))
        if endpoint.hostname != "127.0.0.1" or endpoint.path != "/mcp" or not endpoint.port:
            raise AssertionError("Expected a new loopback MCP endpoint")
        rpc("ping", {}, expected=401)
        token = copy(720)
        rpc("initialize", dict(protocolVersion="2025-11-25"))
        inspect("// live agent edit")
        swift.write_text("// external change")
        closed()
        if swift.read_text() != "// external change":
            raise AssertionError("External edit lost")
        print("Old token rejected and external checkout change revoked the new session")
    finally:
        sdl.SDL_Quit()


if __name__ == "__main__":
    linux_editor.main(exercise)
