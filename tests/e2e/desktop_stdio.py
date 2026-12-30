"""A small scripted MCP client. Launch only an explicitly selected test build."""
import json
import os
import select
import subprocess


class DesktopClient:
    def __init__(self, executable, home):
        self.args = [str(executable), "--mcp"]
        self.env = dict(HOME=str(home), PATH="/usr/bin:/bin", LANG="C.UTF-8")
        self.child = None
        self.count = 0

    def expect_disabled(self):
        check = subprocess.run(self.args, env=self.env, input=b"", capture_output=True, timeout=5)
        if check.stdout or b"Open Shaker" not in check.stderr:
            raise AssertionError("Missing connection instructions when sharing is off")

    def start(self):
        self.child = subprocess.Popen(self.args, env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, bufsize=0)
        reply = self.rpc("initialize", dict(protocolVersion="2025-11-25",
                                          clientInfo=dict(name="scripted-test", version="1"), capabilities={}))
        if reply["serverInfo"]["name"] != "shaker":
            raise AssertionError("Unexpected MCP server")
        self.send(dict(jsonrpc="2.0", method="notifications/initialized"))
        tools = self.rpc("tools/list", {})["tools"]
        if [tool["name"] for tool in tools if tool["annotations"]["readOnlyHint"]] != ["inspect"]:
            raise AssertionError("Incorrect read-only annotation")
        return [tool["name"] for tool in tools]

    def send(self, message):
        packet = memoryview((json.dumps(message) + "\n").encode())
        while packet:
            packet = packet[os.write(self.child.stdin.fileno(), packet):]

    def rpc(self, method, params):
        self.count += 1
        self.send(dict(id=self.count, jsonrpc="2.0", method=method, params=params))
        if not select.select([self.child.stdout], [], [], 12)[0]:
            raise AssertionError("No reply from the desktop helper")
        reply = self.child.stdout.readline()
        if not reply:
            raise EOFError
        value = json.loads(reply)
        if value["id"] != self.count or "error" in value:
            raise AssertionError("Unexpected MCP envelope")
        return value["result"]

    def expect_revoked(self):
        try:
            self.rpc("tools/call", dict(name="inspect"))
        except (EOFError, BrokenPipeError):
            self.child.wait(timeout=3)
            return
        raise AssertionError("Old process retained access")

    def close(self):
        if self.child and self.child.poll() is None:
            self.child.stdin.close()
            try:
                self.child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.child.kill()
                self.child.wait()
