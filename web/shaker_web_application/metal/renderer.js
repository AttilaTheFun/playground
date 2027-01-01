// Only the sources chosen by the editor for this product or preview are in
// the request. Match the ordinary module imports used by the web compiler.
export function requiresMetal(input) {
  const files = input.target?.files ?? input.target ?? [input.source]
  const imports = /^\s*(?:@(?:preconcurrency|_exported|_implementationOnly|testable)\s+)?(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:Isomer)?Metal(?:Kit)?\b/m
  return files.some(source => imports.test(source)
    || (/\bimport\s+Isomer\b/.test(source) && /\bMetalView\s*[({]/.test(source))
    || (/\bimport\s+ShakerWorld\b/.test(source) && /\b(Viewport|ViewportFrame|ProjectedEntity)\b/.test(source)))
}

async function asset(path) {
  const url = new URL(path, import.meta.url)
  if (url.origin !== location.origin) throw Error("Unexpected Metal runtime origin.")
  const response = await fetch(url, { cache: path.includes("?v=") ? "force-cache" : "no-cache" })
  if (!response.ok) throw Error("Missing Metal runtime.")
  return response
}

function base64(bytes) {
  let string = ""
  for (let i = 0; i < bytes.length; i += 8192) string += String.fromCharCode(...bytes.subarray(i, i + 8192))
  return btoa(string)
}

// The opaque guest cannot fetch scripts. Map only the framework modules
// verified against the prepared runtime. No user text enters the document.
async function prepareFrame() {
  const modules = await (await asset("runtime.json")).json()
  const imports = {}
  await Promise.all(modules.map(async ({ name, url, hash }) => {
    if (!/^(?:runtime\/)?[\w-]+\.js$/.test(name)) throw Error("Invalid Metal module.")
    const bytes = await (await asset(url)).arrayBuffer()
    const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))
    if (Array.from(digest, byte => byte.toString(16).padStart(2, "0")).join("") !== hash) {
      throw Error("The Metal runtime does not match the editor. Restage the trial.")
    }
    const base = new URL("/" + name, location.origin)
    const source = new TextDecoder().decode(bytes).replace(
      /(\bfrom\s+|\bimport\(\s*)"(\.\.?\/[\w./-]+\.js)(?:\?v=[\w-]+)?"/g,
      (_, head, file) => head + '"isomer' + new URL(file, base).pathname + '"')
    imports["isomer/" + name] = "data:text/javascript;base64," + base64(new TextEncoder().encode(source))
  }))
  return (await (await asset("frame.html")).text()).replace("IMPORT_MAP", JSON.stringify({ imports }))
}

let template

export async function runMetal({ wasm, container, onStatus }) {
  if (!navigator.gpu) throw Error("WebGPU is required to run a Metal view in this trial.")
  template ??= await prepareFrame()
  let active = true, guest
  function clear() {
    guest?.dispose()
    guest = null
  }
  function stop() {
    active = false
    clear()
  }
  function canMount() {
    // A guest belongs to this run only. Do not start it in the generic
    // fallback overlay, under an editor sheet or after Stop.
    if (!active || !container.isConnected || container.closest("#shaker-run")) return false
    const modal = [...document.querySelectorAll('[aria-modal="true"]')].at(-1)
    return !modal || modal.contains(container)
  }
  function reconcile() {
    if (!active) return
    if (guest?.frame.isConnected && guest.frame.contentWindow === guest.window) return
    clear()
    if (!canMount()) return
    const frame = document.createElement("iframe")
    frame.title = "Metal preview"
    frame.sandbox = "allow-scripts"
    frame.referrerPolicy = "no-referrer"
    frame.allow = "camera 'none'; microphone 'none'; geolocation 'none'; clipboard-read 'none'; clipboard-write 'none'"
    frame.style.cssText = "width:100%;height:100%;border:0;display:block"
    frame.srcdoc = template.replaceAll("TRIAL_NONCE", base64(crypto.getRandomValues(new Uint8Array(24))))
    const { port1, port2 } = new MessageChannel()
    let timer
    function dispose() {
      clearTimeout(timer)
      port1.close()
      frame.onload = null
      frame.remove()
    }
    function failed() {
      if (guest?.frame !== frame) return
      stop()
      const message = document.createElement("p")
      message.textContent = "Couldn’t start the Metal view. Check WebGPU availability."
      container.appendChild(message)
      onStatus(message.textContent)
    }
    frame.onload = () => {
      frame.onload = null
      if (guest?.frame !== frame) return
      if (!canMount() || frame.contentWindow !== guest.window) return clear()
      timer = setTimeout(failed, 20000)
      port1.onmessage = ({ data }) => {
        if (guest?.frame !== frame) return
        if (data !== "ready") return failed()
        clearTimeout(timer)
        port1.close()
        onStatus("Isolated DOM and Metal preview")
      }
      const copy = wasm.slice()
      frame.contentWindow.postMessage(copy, "*", [port2, copy.buffer])
    }
    container.appendChild(frame)
    guest = { frame, window: frame.contentWindow, dispose }
  }
  // Swift presents the surface after run() returns. A browser sheet can
  // replace the entire DOM and discard the nested browsing context. After
  // the host commit, restore only this handle's already-reviewed reactor.
  return { stop, resize() { queueMicrotask(reconcile) }, tree() { return null } }
}
