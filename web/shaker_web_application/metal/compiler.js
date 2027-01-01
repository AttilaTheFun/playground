import { compileWithToolchain } from "../toolchain_driver.js"

async function fetchSDK(path, cache = "no-cache") {
  const response = await fetch(new URL(path, import.meta.url), { cache })
  if (!response.ok) throw Error("Missing Metal SDK file.")
  return response
}

// Build a fresh SDK namespace without copying the compiler, resource directory
// or common library bytes. Never mix the two Isomer archives.
export async function compileMetal(toolchain, input) {
  let manifest, files
  try {
    const spec = await (await fetchSDK("sdk.json")).json()
    if (spec.version !== String(toolchain.manifest.version)) throw Error("Mismatched SDKs.")
    const raw = new Uint8Array(await (await fetchSDK("sdk.gz?v=" + spec.digest, "force-cache")).arrayBuffer())
    const data = raw[0] === 31 && raw[1] === 139
      ? new Uint8Array(await new Response(new Blob([raw]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer())
      : raw
    const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", data))
    if (data.length !== spec.bytes || Array.from(hash, byte => byte.toString(16).padStart(2, "0")).join("") !== spec.digest) {
      throw Error("Corrupt SDK.")
    }
    manifest = { ...toolchain.manifest, sdk: { ...toolchain.manifest.sdk, ...spec.sdk } }
    files = new Map([...toolchain.files].filter(([name]) => !name.startsWith("sdk/")))
    for (const entry of spec.files) {
      const bytes = entry.base ? toolchain.files.get(entry.base) : data.subarray(entry.offset, entry.offset + entry.size)
      if (!bytes || !entry.path.startsWith("sdk/") || files.has(entry.path)) throw Error("Invalid SDK entry.")
      files.set(entry.path, bytes)
    }
  } catch {
    return { ok: false, diagnostics: "The optional Metal SDK is missing or mismatched. Restage it with this editor’s toolchain." }
  }
  return compileWithToolchain({ ...toolchain, manifest, files }, input)
}
