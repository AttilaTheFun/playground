// Evaluated by cdp_eval.js. The renderer belongs to the project, so inspect
// only the run cover, never the shell's canvas.
(async () => {
  const host = window.__shakerHost;
  const gpu = new URLSearchParams(location.search).get("projectRenderer") === "webGPU";
  const projectModules = () => performance.getEntriesByType("resource")
    .filter(entry => new URL(entry.name).pathname.endsWith("/project_renderer.js")).length;
  if (projectModules()) throw new Error("Project renderer loaded before Run");
  const canvas = () => document.querySelector(".run-host canvas");
  async function until(condition, label) {
    const end = performance.now() + 10000;
    while (!condition()) {
      if (performance.now() >= end) throw new Error(label + "\n" + host.logs());
      await new Promise(resolve => setTimeout(resolve, 50));
    }
  }
  const example = new TextDecoder().decode(Uint8Array.from(atob(window.exampleSource), c => c.charCodeAt(0)));
  const source = `import Isomer
import SwiftUI
@main struct Smoke: App {
    var body: some Scene { WindowGroup { LivingTypography() } }
}
${example}`;
  const errors = await host.compile(source, "standalone");
  if (errors) throw new Error(errors.slice(0, 800));
  const edited = "An edit from the browser";
  async function start() {
    await host.run("typography-smoke");
    await until(() => host.uiTree().includes("Pause") && host.uiTree().includes("Glass orb") &&
      document.querySelector(".run-host")?.clientWidth, "No spread");
    if (gpu) {
      await until(() => canvas()?.width && host.logs().includes("Project renderer: WebGPU"), "No WebGPU project");
    } else if (canvas()) throw new Error("Default run unexpectedly created a canvas");
  }
  // Text can reflow even without a gesture. Check the orb itself and stop
  // the clock before comparing the lines on either side of a drag.
  function position() {
    function find(node) {
      if (node.ch?.some(child => child.drag)) return [node.offsetX ?? 0, node.offsetY ?? 0];
      for (const child of node.ch ?? []) {
        const point = find(child);
        if (point) return point;
      }
    }
    return JSON.stringify(find(JSON.parse(window.__isoLastTree)));
  }
  try {
    await start();
    const initial = position();
    if (!initial) throw new Error("Missing orb");
    await until(() => position() !== initial, "Orb never moved");
    await host.tap("Pause");
    await until(() => host.uiTree().includes("Resume"), "Pause did not register");
    const still = position();
    await new Promise(resolve => setTimeout(resolve, 250));
    if (position() !== still) throw new Error("Orb moved while paused");
    const first = host.uiTree();
    await host.swipe("Glass orb", 230, 60);
    await until(() => host.uiTree() !== first, "Drag did not reflow text");
    await host.tap("Resume");
    await until(() => host.uiTree().includes("Pause"), "Resume did not register");
    await host.tap("Edit text");
    await until(() => host.uiTree().includes("Article text"), "Editor did not open");
    await host.typeText("Article text", edited);
    await until(() => host.uiTree().includes(edited), "Edit did not reach the project");
    await host.tap("Done");
    await until(() => !host.uiTree().includes("Article text") && host.uiTree().includes(edited), "Edit lost");
    const old = canvas();
    host.stop();
    if (old?.isConnected) throw new Error("Stop left a canvas mounted");
    await start();
    if (host.uiTree().includes(edited) || (gpu && old === canvas())) throw new Error("Reused previous run");
    if (projectModules() !== (gpu ? 1 : 0)) throw new Error("Unexpected project renderer downloads");
    return "Typography passed";
  } finally {
    host.stop();
  }
})()
