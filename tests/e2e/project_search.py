"""Run the standard editor search check on the unbundled site with CI's Chrome."""
import functools
import http.server
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading

HERE = Path(__file__).resolve().parent


class Site(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()


def check(site):
    chrome = os.getenv("CDP_CHROME") or os.getenv("CHROME") or shutil.which("chrome") or shutil.which("chromium")
    if not chrome:
        sys.exit("Set CHROME to the runner's Chrome executable")
    if not (site / "app/index.html").is_file():
        sys.exit(f"Missing Shaker site at {site}")
    script = (HERE / "project_search.js").read_text(encoding="utf-8")
    script += """
checkProjectSearch().then(() => window.searchResult = "passed",
                          error => window.searchResult = String(error));
true
"""
    handler = functools.partial(Site, directory=str(site))
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, tempfile.TemporaryDirectory() as work:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            result = subprocess.run(
                [sys.executable, HERE.parents[1] / "tools/testing/cdp.py",
                 f"http://127.0.0.1:{server.server_port}/app/", Path(work) / "search.png",
                 "until=document.querySelector('input[aria-label=\"Search projects\"]')",
                 "eval=" + script, "until=window.searchResult", "eval=window.searchResult"],
                env=dict(os.environ, CDP_PROFILE=work, CDP_CHROME=chrome, CDP_CHROME_FLAGS="--no-sandbox"),
                check=True, stdout=subprocess.PIPE, text=True)
            if 'EVAL: "passed"' not in result.stdout.splitlines():
                sys.exit("Project search failed in Chrome\n" + result.stdout)
        finally:
            server.shutdown()
    print("Mixed-case and accented project search passed in Chrome")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
