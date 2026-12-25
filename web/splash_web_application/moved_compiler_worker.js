// The compiler worker at the Playground's address until 0.60, for a page
// opened there before the update and not reloaded since: it asks this file
// to build, and would wait for ever without one. What its person had changed
// is saved already.
self.onmessage = ({ data }) => {
  const message = "The Playground has been updated. Reload this page to build and run.";
  self.postMessage(data.probe ? { id: data.id, status: message } : { id: data.id, ok: false, diagnostics: message });
};
