// Run with bazel test //tools/proof:mac_window_test. Exercise the same JXA
// used by screencapture with CoreGraphics' front-to-back window ordering.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";

const proof = readFileSync(new URL("./proof.py", import.meta.url), "utf8");
const script = proof.match(/MAC_WINDOW_JS = r"""([\s\S]*?)"""/)[1];
const dictionary = fields => ({ objectForKey: key => fields[key] });
const window = (number, width, height, pid = 42, layer = 0, alpha = 1) => dictionary({
  kCGWindowNumber: number, kCGWindowOwnerPID: pid, kCGWindowLayer: layer, kCGWindowAlpha: alpha,
  kCGWindowBounds: dictionary({ Width: width, Height: height }),
});

function select(...windows) {
  return runInNewContext(script + '\nrun(["42"]);', {
    ObjC: { import() {}, castRefToObject: value => value, unwrap: value => value },
    $: { CGWindowListCopyWindowInfo: () => ({ count: windows.length, objectAtIndex: i => windows[i] }) },
  });
}

const editor = window(10, 1280, 820);
const run = window(11, 960, 680);
const distractions = [
  window(1, 1920, 1200, 99),     // another process
  window(2, 600, 400, 42, 101),  // menu
  window(3, 500, 60),           // tooltip
  window(4, 90, 700),           // narrow overlay
  window(5, 900, 600, 42, 0, 0),
  window(0, 900, 600),
];

test("a smaller Run window in front of the editor is captured", () => {
  assert.equal(select(run, editor), "11");
  assert.equal(select(...distractions, run, editor), "11");
  assert.equal(select(window(12, 380, 360), editor), "12");
  assert.equal(select(editor, run), "10");
});

test("single-window runs work and auxiliary windows alone cannot satisfy startup", () => {
  assert.equal(select(...distractions, editor), "10");
  assert.equal(select(...distractions), "");
  assert.equal(select(), "");
});
