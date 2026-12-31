// Only tools/shaker/dev_compile_server.py appends this code, in memory,
// to the loopback development worker. It is never part of the static site.
const browserWorker = self.onmessage;
self.onmessage = async event => {
  const { id, scope, scene, probe, source } = event.data;
  if (scope !== "standalone" || scene || event.data.target !== undefined ||
      (!probe && typeof source !== "string") || !["127.0.0.1", "localhost"].includes(self.location.hostname)) {
    return browserWorker(event);
  }
  if (probe) {
    self.postMessage({ id, status: "dev" });
    return;
  }
  try {
    const response = await fetch("/compile", {
      method: "POST", mode: "same-origin", credentials: "omit", redirect: "error",
      headers: { "Content-Type": "text/plain", "X-Shaker-Development": "1" },
      body: source,
    });
    if (response.status === 422) {
      self.postMessage({ id, ok: false, diagnostics: await response.text() });
    } else if (response.ok) {
      const wasm = new Uint8Array(await response.arrayBuffer());
      self.postMessage({ id, ok: true, wasm }, [wasm.buffer]);
    } else {
      self.postMessage({ id, ok: false, unavailable: true });
    }
  } catch {
    self.postMessage({ id, ok: false, unavailable: true });
  }
};
