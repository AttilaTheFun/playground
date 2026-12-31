// Runs a user build in the page: a full-screen overlay hosting the reactor
// through hot_host.js (the same generic browser host the iOS Shaker's
// web run uses), with a Stop bar. Logs (load status + guest print()) are kept
// for the agent's `logs` tool.
import { runHotBundle } from "./hot_host.js";

export const topModal = () => [...document.querySelectorAll('[aria-modal="true"]')].at(-1);

// Keyboard events in a frame never reach the editor. A dialog can
// appear without a button taking focus first, for example on a paste.
// Give focus back only if the user hasn't moved it somewhere else.
function watchDialogs(frame) {
  let returnFocus = false;
  const observer = new MutationObserver(() => {
    const focused = document.activeElement;
    if (focused !== frame && !returnFocus) return;
    const panel = topModal();
    if (panel && !panel.contains(frame)) {
      if (focused === frame || focused === document.body) {
        returnFocus = true;
        panel.focus({ preventScroll: true });
      }
    } else if (returnFocus) {
      returnFocus = false;
      if (focused === document.body && frame.isConnected) frame.focus({ preventScroll: true });
    }
  });
  observer.observe(document.body, { childList: true, subtree: true });
  return observer;
}

// `dependencies(project)` makes a run's services; `onStop` runs as a run
// ends, before the next one starts.
export function createRunner({ dependencies, projectHost, onStop }) {
  let overlay = null;
  let handle = null;
  let lines = [];
  // Counts the stops, so a run that was loading knows it has been stopped.
  let stops = 0;
  let loading = null;
  // The build's DOM lives in `container`; it is parked in the app's run
  // surface (Shaker's full-screen cover) when one is mounted, and
  // in the fallback overlay (its own Stop bar) otherwise — the headless
  // dev hook runs without the app's cover.
  const container = document.createElement("div");
  container.className = "run-host";
  // A run outside the SwiftUI sheet still needs a stop control. The sheet
  // and inline preview supply their own controls on all screen sizes.
  const bar = document.createElement("div");
  bar.className = "shaker-run-bar";
  bar.innerHTML = '<span>Running your build</span><button type="button" class="run-stop" aria-label="Stop">Stop</button>';
  bar.querySelector(".run-stop").onclick = () => stop();
  let surface = null;
  let surfaceSend = null;
  let fallbackTimer = null;

  function mount(el, send) {
    if (el) {
      surface = el;
      surfaceSend = send;
      if (fallbackTimer) { clearTimeout(fallbackTimer); fallbackTimer = null; }
      if (overlay) overlay.style.display = "none";
      if (container.parentNode !== el) el.append(bar, container);
      if (handle) handle._resize();
      return;
    }
    surface = null;
    surfaceSend = null;
    // React re-renders unmount/remount the surface element (a null ref,
    // then the new element); only a cover that stays gone falls back to
    // the overlay with the run still up.
    if (handle && !fallbackTimer) {
      fallbackTimer = setTimeout(() => { fallbackTimer = null; if (handle && !surface) showFallback(); }, 300);
    }
  }

  function showFallback() {
    const root = ensureOverlay();
    root.append(bar, container);
    root.style.display = "flex";
    if (handle) handle._resize();
  }

  function ensureOverlay() {
    if (overlay) return overlay;
    overlay = document.createElement("div");
    overlay.id = "shaker-run";
    document.body.appendChild(overlay);
    return overlay;
  }

  // The project names the build's home: its files (FileManager's, kept in
  // IndexedDB), UserDefaults and secure items; `environment` is the guest's
  // added variables.
  async function run(wasm, project, environment = {}, additionalDependencies = {}) {
    stop();
    const started = stops;
    const own = lines = [];
    const log = (line) => { own.push(line); if (own.length > 400) own.shift(); };
    // One run loads at a time, as they share the container: one stopped as
    // it loaded is ended here once it's up, before the next one starts.
    const stillWanted = () => { if (started !== stops) throw new Error("the run was stopped as it started"); };
    while (loading) await loading;
    stillWanted();
    if (!surface) fallbackTimer = setTimeout(() => { fallbackTimer = null; if (handle && !surface) showFallback(); }, 800);
    let loaded;
    loading = new Promise((resolve) => { loaded = resolve; });
    try {
      const running = await runHotBundle({
        wasm,
        // The shell and the project have independent rendering surfaces.
        webGPUHost: await projectHost?.(),
        container,
        dependencies: { ...dependencies(project), ...additionalDependencies },
        bundleIdentifier: "dev.isomer.shaker.run." + project,
        environment,
        onLog: (line) => log(line),
        onStatus: (status) => log("[status] " + status),
      });
      if (started !== stops) { running.stop(); container.innerHTML = ""; }
      stillWanted();
      handle = running;
      log("[status] Loaded run");
      const resize = () => handle && handle.resize(container.clientWidth, container.clientHeight);
      resize();
      window.addEventListener("resize", resize);
      handle._resize = resize;
      // A slow load may have outlasted the fallback timer.
      if (!surface && !fallbackTimer) showFallback();
      return "running";
    } catch (error) {
      log("[status] Load failed: " + error);
      throw error;
    } finally {
      loading = null;
      loaded();
    }
  }

  // Orbit carries a complete Isomer runtime and owns its Metal surface,
  // animation clock, audio and compiler worker. Keep them in one document
  // for the life of the Run and let the browser release it all on Stop.
  function runOrbit(url, folder, session) {
    if (loading) return false;
    stop();
    const frame = document.createElement("iframe");
    frame.title = "Orbit";
    frame.name = "shaker-" + folder;
    frame.referrerPolicy = "no-referrer";
    frame.style.cssText = "display:block;border:0;width:100%;height:100%";
    frame.src = url.href;
    const preview = session ? orbitPreview(frame, url, session) : null;
    const viewport = preview ? mountPreview(frame) : null;
    const dialogs = watchDialogs(frame);
    handle = {
      preview,
      _resize() { viewport?.place(); },
      tree: () => ({ k: "viewport", view: "Orbit" }),
      stop() { dialogs.disconnect(); preview?.close(); viewport?.remove(); frame.remove(); }
    };
    lines = ["Orbit uses the built-in flight with this project's Gravity.swift and opening settings.",
             "Use Edit to inspect planets. Changes made in flight stay in the game unless you export a copy."];
    if (!viewport) container.replaceChildren(frame);
    if (!surface) fallbackTimer = setTimeout(() => {
      fallbackTimer = null;
      if (handle && !surface) showFallback();
    }, 800);
    return true;
  }

  // The split view can rebuild the entire detail column on rotation. Even
  // reattaching the very same iframe reloads its document. Keep it mounted
  // and use the inline surface only to measure its current place.
  function mountPreview(frame) {
    const layer = document.createElement("div");
    layer.className = "run-host";
    layer.style.position = "fixed";
    layer.hidden = true;
    layer.append(frame);
    document.body.append(layer);
    function place() {
      const { left, top, width, height } = container.getBoundingClientRect();
      layer.hidden = !width || !height;
      if (!layer.hidden) Object.assign(layer.style, {
        left: left + "px", top: top + "px", width: width + "px", height: height + "px"
      });
    }
    const size = new ResizeObserver(place);
    size.observe(container);
    window.addEventListener("resize", place);
    window.addEventListener("scroll", place, true);
    return { place, remove() {
      size.disconnect();
      window.removeEventListener("resize", place);
      window.removeEventListener("scroll", place, true);
      layer.remove();
    } };
  }

  // A preview has one reader in the bundled game and one in the editor.
  // Keep just the latest change in either direction. A stopped or replaced
  // frame cannot deliver a candidate to the next session.
  function orbitPreview(frame, url, session) {
    let edit = "", revision = "", status = "", waiting;
    function notify(value) {
      if (waiting) { const send = waiting; waiting = null; send(value); }
      else status = value;
    }
    const current = () => {
      try { return handle?.preview?.session === session && frame.contentWindow.location.href === url.href; }
      catch { return false; }
    };
    frame.shakerOrbit = {
      next() {
        if (!edit || !current()) return "";
        const value = edit;
        edit = "";
        return value;
      },
      report(token, text) {
        if (!token || token !== revision || !current()) return false;
        notify(token + "\n" + text.slice(0, 512));
        return true;
      }
    };
    return {
      session,
      revise(token, value) {
        if (!token || value.length > 8192) return false;
        revision = token;
        status = "";
        edit = JSON.stringify({ event: "editor", token, value });
        return true;
      },
      async read() {
        if (status) { const value = status; status = ""; return value; }
        if (waiting) return "";
        return new Promise(resolve => { waiting = resolve; });
      },
      close() {
        delete frame.shakerOrbit;
        revision = edit = "";
        notify("");
      }
    };
  }

  function reviseOrbit(session, revision, source) {
    const preview = handle?.preview;
    return !!preview && preview.session === session && preview.revise(revision, source);
  }

  async function orbitStatus(session) {
    const preview = handle?.preview;
    return preview && preview.session === session ? preview.read() : "";
  }

  function stopOrbit(session) {
    if (!session || handle?.preview?.session !== session) return false;
    stop();
    return true;
  }

  function stop() {
    stops += 1;
    if (fallbackTimer) { clearTimeout(fallbackTimer); fallbackTimer = null; }
    const wasRunning = !!handle;
    if (handle) {
      try { window.removeEventListener("resize", handle._resize); handle.stop(); } catch (_) {}
      handle = null;
    }
    container.innerHTML = "";
    if (overlay) overlay.style.display = "none";
    onStop?.();
    if (wasRunning && surfaceSend) surfaceSend("stopped");
  }

  // --- Driving the run (the agent's ui_tree / tap / type_text / submit / swipe) ---
  // Mirrors the iOS Shaker's HeadlessRun: a node by tree path ("0.2.1")
  // or by label (accessibility label/identifier, text, placeholder); the
  // nearest handler on, inside or above it.
  const param = (n, key) => (n.params || {})[key];
  function uiTree(maxLines = 400) {
    const root = handle && handle.tree();
    if (!root) return "(no tree yet — is the app running?)";
    const lines = [];
    (function walk(n, path, depth) {
      let line = "  ".repeat(depth) + path + " " + (n.k || "box") + (n.view ? "/" + n.view : "");
      if (typeof n.v === "string" && n.v) line += ' "' + n.v.slice(0, 60).replace(/\n/g, " ") + '"';
      if (param(n, "a11yLabel")) line += ' label="' + param(n, "a11yLabel") + '"';
      if (param(n, "a11yId")) line += ' id="' + param(n, "a11yId") + '"';
      if (n.placeholder) line += ' placeholder="' + n.placeholder + '"';
      const caps = [];
      if (n.tap) caps.push("tap"); if (n.edit) caps.push("edit"); if (param(n, "submit")) caps.push("submit"); if (n.drag) caps.push("drag");
      if (caps.length) line += " [" + caps.join(" ") + "]";
      lines.push(line);
      (n.ch || []).forEach((c, i) => walk(c, path + "." + i, depth + 1));
    })(root, "0", 0);
    return lines.length > maxLines ? lines.slice(0, maxLines).join("\n") + `\n… (${lines.length - maxLines} more nodes)` : lines.join("\n");
  }
  function find(target) {
    const root = handle && handle.tree();
    if (!root) return null;
    const wanted = target.trim();
    if (/^[0-9.]+$/.test(wanted)) {
      let n = root;
      for (const part of wanted.split(".").slice(1)) { n = (n.ch || [])[Number(part)]; if (!n) return null; }
      return { node: n, path: wanted };
    }
    let exact = null, prefix = null;
    (function walk(n, path) {
      for (const c of [param(n, "a11yLabel"), param(n, "a11yId"), typeof n.v === "string" ? n.v : null, n.placeholder]) {
        if (!c) continue;
        if (!exact && c.toLowerCase() === wanted.toLowerCase()) exact = { node: n, path };
        if (!prefix && c.toLowerCase().startsWith(wanted.toLowerCase())) prefix = { node: n, path };
      }
      (n.ch || []).forEach((c, i) => walk(c, path + "." + i));
    })(root, "0");
    return exact || prefix;
  }
  function nearest(found, key) {
    const own = key(found.node); if (own) return own;
    const below = (n) => { for (const c of n.ch || []) { const id = key(c) || below(c); if (id) return id; } return null; };
    const inside = below(found.node); if (inside) return inside;
    const root = handle.tree(); const chain = [root]; let n = root;
    for (const part of found.path.split(".").slice(1)) { n = (n.ch || [])[Number(part)]; if (!n) break; chain.push(n); }
    for (const a of chain.reverse().slice(1)) { const id = key(a); if (id) return id; }
    return null;
  }
  async function drive(kind, target, arg) {
    if (!handle) return "error: nothing is running";
    const found = find(target || "");
    if (!found) return `error: no node matching ${target} (call ui_tree)`;
    if (kind === "tap") { const id = nearest(found, (n) => n.tap); if (!id) return `error: nothing tappable at ${target}`; handle.send(id, ""); return "tapped " + found.path; }
    if (kind === "type") { const id = nearest(found, (n) => n.edit); if (!id) return `error: no text field at ${target}`; handle.send(id, arg || ""); return "typed into " + found.path; }
    if (kind === "submit") { const id = nearest(found, (n) => param(n, "submit")); if (!id) return `error: nothing to submit at ${target}`; handle.send(id, ""); return "submitted " + found.path; }
    if (kind === "swipe") {
      const id = nearest(found, (n) => n.drag);
      if (!id) return `error: no DragGesture at ${target} (native scrolling cannot be swiped)`;
      const [dx, dy] = arg;
      for (let step = 1; step <= 8; step++) { const t = step / 8; handle.send(id, `changed:${dx * t},${dy * t}`); await new Promise((r) => setTimeout(r, 16)); }
      handle.send(id, `ended:${dx},${dy}`);
      return `swiped ${found.path} by (${Math.round(dx)}, ${Math.round(dy)})`;
    }
    return "error: unknown action";
  }

  return { run, runOrbit, reviseOrbit, orbitStatus, stopOrbit, stop, mount, uiTree, drive,
           logs: () => (lines.length ? lines.join("\n") : "(no log output yet)") };
}
