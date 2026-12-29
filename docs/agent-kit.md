# Make an interactive Shaker scene in a chat

Attach the kit to a chat that can work with files and run Python. Ask for a change in your own words. For example, “Make a ruby red ceramic vase. Let me tap to knock it over. Frame it vertically and send me the website ZIP and the editable scene.”

## Instructions for the assistant

Work on copies in a private scratch directory. Use a trusted Shaker distribution. Keep the original and any uploaded projects local. Do not publish, fetch an external compiler, or transfer a private file to a hosted editor without the owner's approval.

1. Pick a starter document or use a supplied .shaker file. It is JSON. Use Python to read it, inspect scene.roots and recurse through children by id. Keep IDs and track paths stable. For example, find the vase node in vase.shaker and set material.base.color to [0.54, 0.014, 0.022] for a ruby glaze. These are linear RGB values. Write the changed document to Ruby.shaker. Keep private source and draft fields out of any public package.
2. Run `python3 website.py Ruby.shaker --frame portrait --tap play --sound -o Ruby.zip`. Choices for frame are fit, portrait and landscape. Tap can play or pause the animation, focus the touched object or reset the view. Sound adds a short synthesized contact sound. No packages, keys, internet or Swift toolchain are required to package a scene.
3. Inspect the output using Python's zipfile module. Confirm the CRCs, index.html, app.wasm and scene.json. Check scene.json for unintended content including hidden geometry, names, metadata and lighting. Treat all included scene data as visible to the recipient. The script packages data. Only Shaker validates the actual geometry and animation.
4. If available, use the Shaker CLI to validate the edited document and `shaker website Ruby.shaker --player player.zip --frame portrait --tap play --sound -o Ruby-validated.zip` to export directly from Swift. For a local visual test, unpack your own generated output into a fresh directory, serve it on loopback with `python3 -m http.server 8000 --bind 127.0.0.1`, and open it in a browser. Try touch, scrubbing and lighting. Say which checks actually ran.
5. Return the website ZIP and the editable document to the owner separately. The ZIP runs from a static HTTP server, including inside an iframe. Opening index.html directly from Files does not serve Wasm. Offer hosting only when requested and confirm the audience before sending work outside the conversation.

Swift source edits require a Shaker build or compiler. The viewer only plays scene data. Never claim to have compiled Swift by changing a source string inside a document.

## Build the kit from source

Run these commands at the root of a trusted checkout. The three starter files are the built-in countertop, watch and living room.

```sh
bazel build -c opt //:shaker //studio:viewer
bin="$(bazel info bazel-bin)"
python3 tools/shaker/kit.py --shaker "$bin/shaker" --player "$bin/studio/viewer/player.zip" -o Shaker-Kit.zip
```

To share only the result, upload the unpacked website to a static host with Wasm support. Keep the project and kit separate. To embed it, use an iframe with a title, dimensions and the published page URL. The player needs JavaScript and Wasm. It reads scene.json next to its own index.html. Test the link on the intended device before sending it.
