// One same-origin upgrade, before Isomer opens the shell or any project.
// Isomer stores whole files and individual blocks under
// [bundle, path, optional block index]. Keep their bytes and timestamps.
const oldApp = "dev.isomer.playground";
const newApp = "dev.isomer.shaker";
const marker = "isomer.shaker.imported.v1";
const projectRoot = "Library/Application Support/playground";
function remapPath(bundle, path) {
  if (bundle !== oldApp) return path;
  if (path === projectRoot || path.startsWith(projectRoot + "/")) {
    return "Library/Application Support/shaker" + path.slice(projectRoot.length);
  }
  return path;
}

function destination(bundle) {
  return bundle === oldApp || bundle.startsWith(oldApp + ".run.")
    ? newApp + bundle.slice(oldApp.length) : null;
}

function copyFiles(storage) {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open("isomer-files", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("files");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      const tx = db.transaction("files", "readwrite");
      const store = tx.objectStore("files");
      const occupied = new Set();
      tx.oncomplete = () => { db.close(); resolve(); };
      tx.onabort = () => { db.close(); reject(tx.error); };
      // A project that has already run under the new name owns its
      // entire namespace. Mixing blocks from two versions corrupts files.
      const range = name => IDBKeyRange.bound([name], [name + ".run.\uffff", []]);
      const check = store.getAllKeys(range(newApp));
      check.onsuccess = () => {
        for (const [name] of check.result) occupied.add(name);
        const cursor = store.openCursor(range(oldApp));
        cursor.onsuccess = () => {
          const row = cursor.result;
          if (!row) return;
          const [bundle, path, ...suffix] = row.key;
          const target = destination(bundle);
          if (target && !occupied.has(target)) {
            store.add(row.value, [target, remapPath(bundle, path), ...suffix]);
          }
          row.continue();
        };
        // A page closed during a write may have a newer journal. Copy it
        // before committing so retrying cannot strand a partial library.
        const prefix = "isomer-files:";
        for (const key of Object.keys(storage)) {
          if (!key.startsWith(prefix)) continue;
          const bundle = key.slice(prefix.length);
          const target = destination(bundle);
          if (!target || occupied.has(target) || storage.getItem(prefix + target) !== null) continue;
          const entries = Object.entries(JSON.parse(storage.getItem(key)));
          const moved = entries.map(([path, value]) => [remapPath(bundle, path), value]);
          storage.setItem(prefix + target, JSON.stringify(Object.fromEntries(moved)));
        }
      };
    };
  });
}

export async function migrateProjects() {
  const storage = window.localStorage;
  if (storage.getItem(marker)) return;
  const names = [
    ["isomer.playground.file:playground/", "isomer.shaker.file:shaker/"],
    ["isomer.playground.project-keychain:", "isomer.shaker.project-keychain:"],
    [oldApp + ".graphics.", newApp + ".graphics."],
  ];
  const items = new Map([
    ["isomer.playground.openrouter-key", "isomer.shaker.openrouter-key"],
    ["isomer-secure-store:com.LoganShire.Playground\u001fopenRouter",
     "isomer-secure-store:com.LoganShire.Shaker\u001fopenRouter"],
    ["isomer-secure-store:dev.isomer.playground\u001fopenRouter",
     "isomer-secure-store:com.LoganShire.Shaker\u001fopenRouter"],
  ]);
  for (const key of Object.keys(storage)) {
    for (const [prefix, next] of names) {
      if (key.startsWith(prefix)) items.set(key, next + key.slice(prefix.length));
    }
    const guest = "isomer-guest-secure-store:";
    if (key.startsWith(guest)) {
      let tuple;
      try { tuple = JSON.parse(key.slice(guest.length)); } catch { continue; }
      if (!Array.isArray(tuple) || typeof tuple[0] !== "string") continue;
      const bundle = destination(tuple[0]);
      if (bundle) items.set(key, guest + JSON.stringify([bundle, ...tuple.slice(1)]));
    }
  }
  for (const [old, next] of items) {
    const value = storage.getItem(old);
    if (value !== null && storage.getItem(next) === null) storage.setItem(next, value);
  }
  await copyFiles(storage);
  storage.setItem(marker, "1");
}
