// Run with standard_editor.cjs <site> --project-runs. The browser context is
// disposable. Both apps intentionally use the same file, preference and
// synthetic keychain key. The program and the storage owner must agree.
module.exports = async function checkRuns(page, item, label) {
  const source = id => `import SwiftUI
import Foundation
import PlatformServices

@main struct Demo: App {
    var body: some Scene { WindowGroup { Scores() } }
}
struct Scores: View {
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var file: URL { folder.appendingPathComponent("fixture-score.txt") }
    @State private var status = "Waiting"

    func show(save: Bool) async {
        guard let keychain = PlatformDependencies.keychain else { status = "Missing service"; return }
        if save {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? Data("${id}".utf8).write(to: Self.file)
            UserDefaults.standard.set("${id}", forKey: "fixture-score")
            try? await keychain.set(value: Array("${id}".utf8), for: "fixture-score")
        }
        let file = (try? Data(contentsOf: Self.file)).map { String(decoding: $0, as: UTF8.self) }
        let preference = UserDefaults.standard.string(forKey: "fixture-score")
        let login = try? await keychain.get(key: "fixture-score")
        let item = login.map { String(decoding: $0, as: UTF8.self) }
        status = [file, preference, item].map { $0 ?? "Empty" }.joined(separator: "/")
    }

    var body: some View {
        VStack {
            Text("Runner ${id}")
            Text("Stored " + status)
            Button("Inspect") { Task { await show(save: false) } }
            Button("Save score") { Task { await show(save: true) } }
        }
    }
}`;
  const edit = async (name, id) => {
    await item(name).click();
    await label("Edit").click();
    const code = label("Code");
    await page.waitForFunction(() => document.querySelector('textarea[aria-label="Code"]')?.value.length > 50);
    await code.fill(source(id));
    await item("Save").click();
    await code.waitFor({ state: "hidden" });
  };
  const inspect = async (name, id, fresh = false) => {
    await item(name).click();
    await label("Run").click();
    await page.waitForFunction(() => window.__shakerHost.uiTree().includes("Runner ") ||
      document.body.innerText.toLowerCase().includes("build failed"), null, { timeout: 120000 });
    const tree = () => page.evaluate(() => window.__shakerHost.uiTree());
    const actual = await tree();
    if (!actual.includes("Runner ")) throw Error((await page.locator("body").innerText()).slice(-700));
    assert.equal(actual.match(/Runner (First|Second)/)?.[1], id, name);
    const check = async (button, value) => {
      await page.evaluate(target => window.__shakerHost.tap(target), button);
      await page.waitForFunction(() => /Stored (?!Waiting)[A-Za-z/]+/.test(window.__shakerHost.uiTree()));
      const observed = (await tree()).match(/Stored ([A-Za-z/]+)/)?.[1];
      assert.equal(observed, [value, value, value].join("/"), name + " file, preference and keychain");
    };
    await check("Inspect", fresh ? "Empty" : id);
    if (fresh) {
      await page.evaluate(() => window.__shakerHost.tap("Save score"));
      await page.waitForFunction(() => !window.__shakerHost.uiTree().includes("Stored Empty"));
      await check("Inspect", id);
    }
    await page.evaluate(() => window.__shakerHost.stop());
    await label("Edit").waitFor();
  };
  const assert = require("node:assert/strict");
  await edit("Counter", "First");
  await edit("Living Typography", "Second");
  await inspect("Counter", "First", true);
  await inspect("Living Typography", "Second", true);
  await inspect("Counter", "First");
  await page.reload();
  await inspect("Living Typography", "Second");
  await inspect("Counter", "First");
};
