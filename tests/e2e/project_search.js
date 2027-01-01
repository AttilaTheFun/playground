// Shared by the packaged editor check and the runner's headless Chrome.
// Wait for each list update so an old frame cannot satisfy a later check.
async function checkProjectSearch() {
  const visible = name => document.body.innerText.split("\n").includes(name);
  const search = () => document.querySelector('input[aria-label="Search projects"]');
  async function waitFor(condition, step) {
    const deadline = Date.now() + 10000;
    while (!condition()) {
      if (document.body.innerText.includes("Uncaught RuntimeError")) throw Error("WebAssembly trap during " + step);
      if (Date.now() >= deadline) throw Error("Timed out during " + step);
      await new Promise(resolve => setTimeout(resolve, 50));
    }
  }
  function fill(input, query) {
    input.focus();
    input.value = query;
    input.dispatchEvent(new Event("input", { bubbles: true }));
  }
  const enter = query => fill(search(), query);
  const product = name => document.querySelector('[data-testid="product-' + name + '"]');
  const project = name => [...document.querySelectorAll('[data-testid^="branch-"]')]
    .some(row => row.innerText.trim() === name);
  await waitFor(() => search() && project("Examples") && product("DatePlanner") && product("Pokedex"), "launch");
  // Studio is an editor caption on scene rows, never a separate project.
  const standalone = [...document.querySelectorAll("span,button")]
    .some(row => row.innerText.trim() === "3D Studio" && !row.closest('[data-testid^="content-"]'));
  if (standalone || visible("Scenes")) throw Error("Studio still has a separate sidebar entry");

  // Search filters packages. Create two ordinary ones in this disposable profile.
  async function click(title) {
    const control = () => [...document.querySelectorAll("span,button")].find(row => row.innerText.trim() === title);
    await waitFor(control, title);
    control().click();
  }
  async function create(name) {
    document.querySelector('[aria-label="Project Options"]').click();
    await click("New Project…");
    const field = () => document.querySelector('input[placeholder="Untitled"]');
    await waitFor(field, "new project");
    fill(field(), name);
    await click("Create");
    await waitFor(() => !field() && project(name), "creation of " + name);
  }
  await create("Date Planner");
  await create("Pokédex");
  enter(" sTUdiO ");
  await waitFor(() => visible("No Results") && !project("Examples") && !visible("3D Studio"), "Studio search");
  enter(" pLaNnEr ");
  await waitFor(() => project("Date Planner") && !project("Pokédex") && !project("Examples"), "mixed-case search");
  enter("POKÉ");
  await waitFor(() => project("Pokédex") && !project("Date Planner") && !project("Examples"), "accented search");
  enter("");
  await waitFor(() => project("Date Planner") && project("Pokédex") && project("Examples"), "clear");
}
if (typeof module !== "undefined") module.exports = checkProjectSearch;
