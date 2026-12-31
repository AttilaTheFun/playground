# Reading Room

Open Package.swift in Xcode or run `swift run ReadingRoom` on macOS. Change the vase height, chair angle or weight, then choose **Push vase**. Drag the time slider to inspect the impact and rewind. A heavier vase can stay on the table. The controls come from the `@Editable` fields in [Scene.swift](Sources/ReadingRoom/Scene.swift).

The checkout uses the neighboring Shaker package. The Examples folder installed by Shaker uses the same Swift sources under `Sources/ReadingRoom` and pins Shaker on GitHub. An external SwiftPM build may need the network to resolve that revision. Only build trusted Swift. It runs as native code with your permissions.

## Export a document

Pipe a JSON object to `swift run ReadingRoom` to export a document and print its inspector fields. For a delayed input stream, use `swift run ReadingRoom --export`. Each output must be a new file. These commands assume the [shaker CLI](../../docs/automation.md) is on your PATH.

```sh
echo '{"output":"Room.shaker"}' | swift run ReadingRoom
shaker validate Room.shaker --closed
shaker render Room.shaker --width 960 --height 540 --samples 12 -o Room.png
shaker simulate Room.shaker --push vase --steps 180 -o After.shaker
```

The chair and lamp are decoration. The floor and an invisible box approximating the tabletop support the vase. A push sends the vase over the edge. The JSON events include the fall and the fragments hitting the floor.

## Revise the same project

Rename the chair, then ask Swift for a heavier vase. Rebuilding with `previous` preserves compatible visual changes and the values of unchanged inputs. Look for the chair’s new name in the inspection output.

```sh
echo '[{"rename":{"path":"chair","name":"Window seat"}}]' | shaker edit Room.shaker --edits - -o Edited.shaker
echo '{"previous":"Edited.shaker","inputs":{"weight":2.5},"output":"Heavy.shaker"}' | swift run ReadingRoom
shaker inspect Heavy.shaker --path chair
shaker simulate Heavy.shaker --push vase --steps 180 -o Settled.shaker
```

The same impulse leaves the heavier vase on the table. Open Heavy.shaker in Studio to keep editing. It includes the resolved scene, the last generated baseline and the Swift model. The integrated editor can rebuild the model with **Build scene**. Use `swift run` after editing the package so the code compiled and the text copied into the project agree.

To use your own scene, replace Scene.swift with a file defining `func makeScene() -> Scene` or `func makeScene(_ inputs: SceneInputs) -> Scene`. The first form takes no overrides. Add products for extra imports in Package.swift. Only modules included in the host's scene SDK are available for compiling in Studio.
