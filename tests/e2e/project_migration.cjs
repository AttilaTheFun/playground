// With playwright-core and Chromium, pass the combined site's folder.
// All storage lives in isolated browser contexts with synthetic values.
// Any URL outside the test site is blocked.
const { chromium } = require("playwright-core");
const { join, resolve } = require("node:path");
const assert = require("node:assert/strict");
const root = resolve(process.argv[2]);
async function check() {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const base = "https://shaker.test/shaker/";
  try {
    for (const mode of ["blocks", "legacy", "empty", "existing"]) {
      const p = await browser.newPage({ viewport: { width: 1420, height: 875 } });
      const errors = [];
      p.on("pageerror", (e) => {
        errors.push(e.message);
        console.log("ERROR", e.message.slice(0, 300));
      });

      await p.route("**/*", async (r) => {
        const u = r.request().url().split("?")[0];
        if (u === base + "seed") return r.fulfill({ body: "<!doctype html>test", contentType: "text/html" });
        if (!u.startsWith(base)) return r.abort();
        let path = u.slice(base.length);
        if (path.includes("..")) return r.abort();
        if (!path || path.endsWith("/")) path += "index.html";
        try {
          await r.fulfill({
            path: join(root, path),
            headers: {
              "Cross-Origin-Embedder-Policy": "require-corp",
              "Cross-Origin-Opener-Policy": "same-origin",
            },
          });
        } catch {
          if (path !== "app/toolchain/manifest.json") errors.push("Missing " + path);
          await r.abort();
        }
      });
      await p.goto(base + "seed");
      await p.evaluate(async (mode) => {
        if (mode === "empty") return;
        const old = "dev.isomer.playground",
          next = "dev.isomer.shaker";
        const lib = "Library/Application Support/";
        const seed = JSON.stringify({
          projects: [{ id: "A", name: "Hand edited" }],
          selection: "A",
          seenTemplates: [],
        });
        const sources = {
          "projects.json": seed,
          "A/App.swift": "import SwiftUI\n// handwritten 🐆\n",
          "A/chat.json": JSON.stringify([
            { id:"1", role:"user", text:"Saved before the update" },
            { id:"2", role:"assistant", text:"An older reply", toolCalls:[{id:"a",name:"build",arguments:{}}] },
            { id:"3", role:"tool", text:"ok", toolCallID:"a", toolName:"build" },
            { id:"4", role:"assistant", text:"This history is read only." },
          ], null, 2),
        };
        localStorage.setItem('isomer.playground.project-keychain:["A","foo"]', "T0s=");
        localStorage.setItem("isomer-secure-store:com.LoganShire.Playground\u001fopenRouter", "ZmFrZQ==");
        localStorage.setItem("isomer.playground.openrouter-key", "unused");
        if (mode === "existing")
          localStorage.setItem("isomer-secure-store:com.LoganShire.Shaker\u001fopenRouter", "existing");
        if (mode === "legacy") {
          for (const [key, text] of Object.entries(sources))
            localStorage.setItem(
              "isomer.playground.file:playground/" + key,
              btoa(unescape(encodeURIComponent(text))),
            );
          return;
        }
        const db = await new Promise((y, n) => {
          let r = indexedDB.open("isomer-files", 1);
          r.onupgradeneeded = () => r.result.createObjectStore("files");
          r.onsuccess = () => y(r.result);
          r.onerror = n;
        });
        const tx = db.transaction("files", "readwrite"),
          s = tx.objectStore("files");
        function file(id, path, text) {
          const data = new TextEncoder().encode(text);
          s.put({ type: "file", blocks: true, size: data.length, mtime: 1 }, [id, path]);
          s.put(data, [id, path, 0]);
        }
        for (const [path, text] of Object.entries(sources)) {
          file(old, lib + "playground/" + path, text);
          if (mode === "existing")
            file(next, lib + "shaker/" + path, text.replace("Hand edited", "Current project"));
        }
        file(old + ".run.A", "Documents/Example", "Saved run");
        file("other", "Documents/Example", "No copy");
        await new Promise((y, n) => {
          tx.oncomplete = y;
          tx.onabort = n;
        });
        db.close();
      }, mode);
      // Migration should neither consume nor duplicate old credentials.
      await p.addInitScript(() => {
        const get = Storage.prototype.getItem;
        window.credentialAccess = [];
        for (const method of ["getItem", "setItem", "removeItem"]) {
          const original = Storage.prototype[method];
          Storage.prototype[method] = function(key, ...args) {
            if (/openrouter/i.test(key)) window.credentialAccess.push(method);
            return original.call(this, key, ...args);
          };
        }
        window.testItem = key => get.call(localStorage, key);
      });
      await p.goto(base + "app/", { waitUntil: "domcontentloaded" });
      let want = mode === "empty" ? "Examples" : mode === "existing" ? "Current project" : "Hand edited";
      try {
        await p.getByText(want, { exact: true }).first().waitFor({ timeout: 18000 });
      } catch (e) {
        console.log((await p.locator("body").innerText()).slice(0, 500));
        throw e;
      }
      await p.waitForFunction(() => window.__shakerHost !== undefined);

      console.log(mode, await p.title());
      assert.equal(await p.title(), "Shaker");
      if (mode !== "empty") {
        const checkKeys = async () => assert.deepEqual(await p.evaluate(() => [
          window.credentialAccess,
          window.testItem("isomer-secure-store:com.LoganShire.Playground\u001fopenRouter"),
          window.testItem("isomer-secure-store:com.LoganShire.Shaker\u001fopenRouter"),
          window.testItem("isomer.playground.openrouter-key"),
          window.testItem("isomer.shaker.openrouter-key"),
        ]), [[], "ZmFrZQ==", mode === "existing" ? "existing" : null, "unused", null]);
        await p.getByText("History", { exact: true }).click();
        await p.getByText("Saved before the update", { exact: true }).waitFor();
        await p.getByText("This history is read only.", { exact: true }).waitFor();
        await p.getByText("Source", { exact: true }).click();
        await p.getByText(/handwritten 🐆/).waitFor();
        const chatBytes = () => p.evaluate(async () => {
          const { openAppFiles } = await import("./runtime/file_system.js");
          const fs = await openAppFiles("dev.isomer.shaker");
          return Array.from(fs.read("/home/app/Library/Application Support/shaker/A/chat.json"));
        });
        const prior = await chatBytes();
        assert(prior.length > 50);
        await p.getByText("Edit source", { exact: true }).click();
        const code = p.getByLabel("Code", { exact: true });
        const expectedSource = "import SwiftUI\n// handwritten 🐆\n";
        await p.waitForFunction(text => document.querySelector('textarea[aria-label="Code"]')?.value === text,
          expectedSource);
        await code.fill(expectedSource + "// another edit\n");
        await p.getByText("Save", { exact: true }).click();
        await code.waitFor({ state: "hidden" });
        await p.getByText(/another edit/).waitFor();
        await checkKeys();
        const login = 'isomer.shaker.project-keychain:["A","foo"]';
        assert.equal(await p.evaluate(key => localStorage.getItem(key), login), "T0s=");
        await p.evaluate(key => localStorage.removeItem(key), login);
        await p.reload();
        await p.getByText(want, { exact: true }).first().waitFor({ timeout: 16000 });
        await p.getByText(/another edit/).waitFor();
        await checkKeys();
        assert.equal(await p.evaluate(key => localStorage.getItem(key), login), null);
        assert.deepEqual(await chatBytes(), prior);
        if (mode === "blocks" || mode === "existing") {
          const values = await p.evaluate(async () => {
            const { openAppFiles } = await import("./runtime/file_system.js");
            const read = async (id, path) =>
              new TextDecoder().decode((await openAppFiles(id)).read("/home/app/" + path));
            return [
              await read("dev.isomer.playground", "Library/Application Support/playground/A/App.swift"),
              await read("dev.isomer.shaker", "Library/Application Support/shaker/A/App.swift"),
              await read("dev.isomer.shaker.run.A", "Documents/Example"),
            ];
          });
          assert.equal(values[0] + "// another edit\n", values[1]);
          assert.equal(values[2], "Saved run");
        }
      }
      assert.deepEqual(errors, []);
      await p.close();
    }
  } finally {
    await browser.close();
  }
}
check().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
