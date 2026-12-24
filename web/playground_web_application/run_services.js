// What a project keeps in the page: its keychain's items, apart from every
// other project's.
const page = "isomer.playground.";
const toBase64 = (bytes) => { let s = ""; for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000)); return btoa(s); };
const fromBase64 = (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));

/** The keychain of one project's run. The project is fixed as the run
 *  starts: a run that ended can still finish what it had begun, and must
 *  find its own items then, not the next run's. */
export function projectKeychain(storage, project) {
  const item = (key) => page + "project-keychain:" + JSON.stringify([project, key]);
  return {
    async get(key) { const v = storage.getItem(item(key)); if (v === null) throw new Error("absent"); return fromBase64(v); },
    async set(value, key) { storage.setItem(item(key), toBase64(value)); },
    async delete(key) { storage.removeItem(item(key)); },
  };
}

/** Until 0.59 every project shared one keychain. Nothing reads it any more,
 *  and it can hold passwords: its items are removed. */
export function removeSharedKeychain(storage) {
  const keys = Array.from({ length: storage.length }, (_, i) => storage.key(i));
  for (const key of keys) if (key.startsWith(page + "run-keychain:")) storage.removeItem(key);
}
