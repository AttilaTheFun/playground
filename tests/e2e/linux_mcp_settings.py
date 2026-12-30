"""Drive Settings and a trusted STDIO helper on a fresh, private display."""

import json
import time

from desktop_stdio import DesktopClient
import linux_editor


def exercise(home, ui, child):
    executable = child.args[0]
    client = DesktopClient(executable, home)
    folder = home / "test"
    folder.mkdir()
    swift = folder / "Main.swift"
    swift.write_text("// private draft")
    env = dict(DISPLAY=ui.address, HOME=str(home), XDG_DATA_HOME=str(home / ".local/share"),
               PATH="/usr/bin:/bin", LANG="C.UTF-8", LIBGL_ALWAYS_SOFTWARE="1",
               ISO_SHAKER_OPEN_PROJECT="Counter", RUNFILES_DIR=executable + ".runfiles")

    def ready(process):
        for _ in range(120):
            if process.poll() is not None:
                raise AssertionError("Shaker did not remain open")
            if (home / ".local/share/shaker/projects.json").exists():
                break
            time.sleep(.1)
        time.sleep(1.7)

    def connect_idle():
        if client.start() != ["inspect", "replace_source"]:
            raise AssertionError("Wrong MCP permission")
        reply = client.rpc("tools/call", {"name": "inspect"})
        if not reply.get("isError") or "No active document" not in reply["content"][0]["text"]:
            raise AssertionError("Access to a document without an active editor")

    def open_file():
        ui.click(317, 112)
        ui.click(385, 249)
        ui.type(str(folder))
        ui.click(337, 282)
        time.sleep(.7)
        reply = client.rpc("tools/call", {"name": "inspect"})
        if reply.get("isError"):
            raise AssertionError("Opening a document did not attach it")
        return json.loads(reply["content"][0]["text"])

    try:
        ready(child)
        client.expect_disabled()
        ui.click(70, 112)
        ui.click(121, 210)
        client.expect_disabled()
        ui.click(353, 346)  # Allow Editing
        time.sleep(.6)
        connect_idle()
        ui.click(165, 112)  # Done
        old = open_file()
        if old["source"] != swift.read_text():
            raise AssertionError("Settings did not authorize the selected document")
        # A second app contending for the same bridge must not replace the
        # running editor or clear the preference read by the next launch.
        with linux_editor.process([executable], env=env, cwd=home) as duplicate:
            ready(duplicate)
            reply = client.rpc("tools/call", {"name": "inspect"})
            if reply.get("isError") or json.loads(reply["content"][0]["text"]) != old:
                raise AssertionError("A competing launch changed the active document")
        print("Competing launch left the original connection and revision intact")
        child.terminate()
        child.wait(timeout=5)
        client.expect_revoked()
        client.expect_disabled()
        print("Global opt-in with no project, live attachment, quit with active file passed")

        with linux_editor.process([executable], env=env, cwd=home) as second:
            ready(second)
            connect_idle()
            new = open_file()
            if new["source"] != old["source"] or new["revision"] == old["revision"]:
                raise AssertionError("An editor grant survived relaunch")
            ui.click(817, 215)  # Disconnect from the editor
            time.sleep(.4)
            client.expect_revoked()
            client.expect_disabled()
        with linux_editor.process([executable], env=env, cwd=home) as third:
            ready(third)
            client.expect_disabled()
        print("Relaunch used a fresh endpoint, Disconnect stayed off after a second relaunch")
    finally:
        client.close()


if __name__ == "__main__":
    linux_editor.main(exercise)
