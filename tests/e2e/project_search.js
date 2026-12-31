// Shared by the packaged editor check and the runner's headless Chrome.
// Wait for each list update so an old frame cannot satisfy a later check.
async function checkProjectSearch(expectStudio = true) {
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
  function enter(query) {
    const input = search();
    input.focus();
    input.value = query;
    input.dispatchEvent(new Event("input", { bubbles: true }));
  }
  await waitFor(() => search() && visible("Date Planner") && visible("Pokédex"), "launch");
  if (visible("3D Studio") !== expectStudio) throw Error("Unexpected Studio sidebar visibility");
  if (document.body.innerText.split("\n").some(line => line.trim().toLowerCase() === "scenes")) {
    throw Error("Studio still has a separate Scenes section");
  }
  enter(" sTUdiO ");
  await waitFor(() => !visible("Date Planner") && visible("3D Studio") === expectStudio, "Studio search");
  if (expectStudio && visible("No Results")) throw Error("Empty state covers Studio");
  enter("pLaNnEr");
  await waitFor(() => visible("Date Planner") && !visible("Pokédex") && !visible("3D Studio"), "mixed-case search");
  enter("POKÉ");
  await waitFor(() => visible("Pokédex") && !visible("Date Planner"), "accented search");
  enter("");
  await waitFor(() => visible("Date Planner") && visible("Pokédex") && visible("Living Typography"), "clear");
}
if (typeof module !== "undefined") module.exports = checkProjectSearch;
