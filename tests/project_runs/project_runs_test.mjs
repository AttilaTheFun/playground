// The page's runs, one project after another: a run that was stopped keeps
// to its own project's keychain, and one stopped as it loads never comes up.
// The host (hot_host.js) is this test's: it hands over what each run got.
import { copyFileSync, mkdtempSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [runner, services] = process.argv.slice(2);
const directory = mkdtempSync(join(process.env.TEST_TMPDIR || "/tmp", "runs-"));
writeFileSync(join(directory, "package.json"), '{"type": "module"}');
copyFileSync(runner, join(directory, "hot_runner.js"));
copyFileSync(services, join(directory, "run_services.js"));
writeFileSync(join(directory, "hot_host.js"), "export const runHotBundle = (options) => globalThis.runHotBundle(options);");

let failures = 0;
function check(name, found, expected) {
  const ok = JSON.stringify(found) === JSON.stringify(expected);
  if (!ok) failures += 1;
  console.log(ok ? `ok ${name}` : `FAIL ${name}: ${JSON.stringify(found)}, expected ${JSON.stringify(expected)}`);
}
const outcome = (promise) => promise.then((value) => value, (error) => "error: " + error.message);
const settle = () => new Promise((resolve) => setTimeout(resolve, 5));

const element = () => ({ style: {}, innerHTML: "", append() {}, appendChild() {}, querySelector: () => ({}) });
globalThis.document = { createElement: element, body: element() };
globalThis.window = { addEventListener() {}, removeEventListener() {} };
const items = new Map();
const storage = {
  getItem: (key) => items.get(key) ?? null, setItem: (key, value) => { items.set(key, value); },
  removeItem: (key) => { items.delete(key); }, key: (at) => [...items.keys()][at] ?? null, get length() { return items.size; },
};

// Each run as the host got it; `up` ends its loading.
const runs = [];
globalThis.runHotBundle = (options) => new Promise((resolve) => {
  const run = { ...options, live: false };
  run.up = () => { run.live = true; resolve({ resize() {}, tree: () => run.bundleIdentifier, stop() { run.live = false; } }); };
  runs.push(run);
});

const load = (name) => import(pathToFileURL(join(directory, name)).href);
const { createRunner } = await load("hot_runner.js");
const { projectKeychain, removeSharedKeychain } = await load("run_services.js");
const page = createRunner({ dependencies: (project) => ({ keychain: projectKeychain(storage, project) }) });
const bytes = (text) => new TextEncoder().encode(text);
const read = (keychain, key) => outcome(keychain.get(key).then((value) => new TextDecoder().decode(value)));
const startUp = async (project) => { const result = outcome(page.run("wasm", project)); await settle(); runs.at(-1).up(); return result; };

// A runs, then B; A's late calls find A's items.
check("A runs", await startUp("A"), "running");
const a = runs.at(-1);
await a.dependencies.keychain.set(bytes("A's"), "token");
check("B runs", await startUp("B"), "running");
const b = runs.at(-1);
check("A was stopped", [a.live, b.live], [false, true]);
await b.dependencies.keychain.set(bytes("B's"), "token");
check("A reads its own item late", await read(a.dependencies.keychain, "token"), "A's");
await a.dependencies.keychain.set(bytes("A's, late"), "token");
check("A's late write leaves B's item", await read(b.dependencies.keychain, "token"), "B's");
await a.dependencies.keychain.delete("token");
check("A's late delete leaves B's item", await read(b.dependencies.keychain, "token"), "B's");
check("A's is gone", await read(a.dependencies.keychain, "token"), "error: absent");
a.onLog("late");
check("A's late output isn't in B's log", page.logs().includes("late"), false);
check("homes", [a.bundleIdentifier, b.bundleIdentifier], ["dev.isomer.playground.run.A", "dev.isomer.playground.run.B"]);

// B is asked for while A loads: A is ended as it comes up, then B loads.
const count = runs.length;
const first = outcome(page.run("wasm", "A")), second = outcome(page.run("wasm", "B"));
await settle();
check("one run loads at a time", runs.length, count + 1);
const loading = runs.at(-1);
loading.up();
check("A never came up", [await first, loading.live], ["error: the run was stopped as it started", false]);
await settle();
runs.at(-1).up();
check("B did", [await second, runs.at(-1).live, page.uiTree().includes("no tree")], ["running", true, false]);

// A run stopped as it loads, and one that fails, leave the way free.
const stopped = outcome(page.run("wasm", "A"));
await settle(); page.stop(); runs.at(-1).up();
check("stopped as it loads", [await stopped, runs.at(-1).live], ["error: the run was stopped as it started", false]);
const host = globalThis.runHotBundle;
globalThis.runHotBundle = async () => { throw new Error("no memory"); };
check("a failed load", await outcome(page.run("wasm", "A")), "error: no memory");
globalThis.runHotBundle = host;
check("the next one runs", await startUp("B"), "running");
page.stop();

// The keychain every project shared until 0.59 goes, and nothing else.
items.clear();
const kept = { "isomer.playground.openrouter-key": "1", "isomer.playground.file:playground/a": "2", 'isomer.playground.project-keychain:["A","token"]': "3", "other.site": "4" };
for (const [key, value] of Object.entries({ "isomer.playground.run-keychain:token": "x", ...kept, "isomer.playground.run-keychain:": "y", "isomer.playground.run-keychain:z": "z" })) storage.setItem(key, value);
removeSharedKeychain(storage);
check("the shared keychain is removed", Object.fromEntries(items), kept);
removeSharedKeychain(storage);
check("a second time changes nothing", Object.fromEntries(items), kept);

console.log(failures ? `${failures} failed` : "all passed");
process.exit(failures ? 1 : 0);
