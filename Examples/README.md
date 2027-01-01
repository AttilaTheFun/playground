# Examples

Each product in this Swift package is a complete SwiftUI app. Open
[Package.swift](Package.swift) in Xcode, choose a scheme, then run it.
The package uses Swift 6.2 or newer, macOS 14 or iOS 17, and the public
[Shaker 0.74.1 release](https://github.com/AttilaTheFun/shaker/releases/tag/v0.74.1).
The first build needs network access to resolve the dependencies.

On a Mac, you can also run these commands in this directory.

```sh
swift run LivingRoom
swift run 2048
swift test
```

Each app has an `App.swift` entry point with a SwiftUI preview. Start with
the files below to change how it works.

| Product | Try it |
| --- | --- |
| [LivingRoom](Sources/LivingRoom/LivingRoom.swift) | Drag to orbit Sunday afternoon. Move the seating group to carry the table, books and coffee cup together. |
| [PocketWatch](Sources/PocketWatch/WatchTrain.swift) | Pause the camera move and scrub through the escapement’s five beats per second. |
| [Slalom](Sources/Slalom/Course.swift) | Drag through the flags. Change `gateWidth()` or `downhillSpeed()` to adjust the challenge. |
| [FallingVase](Sources/FallingVase/Countertop.swift) | Change the push force, press Play and scrub back through the fracture. |
| [2048](Sources/Game2048/Game2048.swift) | Swipe to merge pairs of tiles. The target is named `Game2048`. |
| [Pokedex](Sources/Pokedex/Models.swift) | Search PokéAPI and mark the games in which you’ve caught a Pokémon. |
| [MapExplorer](Sources/MapExplorer/CityMap.swift) | Visit the ferry route and try the zoom, tilt, rotate and pan controls. |
| [HackerNews](Sources/HackerNews/Feed.swift) | Read the top stories, expand replies and follow an article link. |
| [DatePlanner](Sources/DatePlanner/PlannerStore.swift) | Add and edit events grouped by day. |
| [LivingTypography](Sources/LivingTypography/LivingTypography.swift) | Drag the orb, then edit the article to see the columns reflow. |
| [MemeCreator](Sources/MemeCreator/MemeCreatorScreen.swift) | Choose a photo, drag the caption and rotate the text. |

LivingRoom, PocketWatch and FallingVase share [ScenePlayer](Sources/ScenePlayer),
which draws their editable scene graphs with Metal. Pokédex and Date Planner
save JSON in Application Support. The map, story feed, PokéAPI and sample
photos use network services. Living Typography includes the original ZeroKit
MIT notice in its source file.

## Edit a scene in Shaker

Open this package in Shaker and choose **Falling Vase** in **Content**.
Select the vase and change its height or glaze. Shaker autosaves the edit. Open the SwiftUI
preview in [App.swift](Sources/FallingVase/App.swift) or run FallingVase
to see the new shape. Change the breaking energy and replay the same push
to compare impacts. The simulation reads the values in
[Countertop.swift](Sources/FallingVase/Countertop.swift).

**Living Room** opens the books and vase on the coffee table. **Solstice
Print** opens the framed art. **Pocket Watch** opens the case and bezel.
Select **Crown & Bow** for the winding assembly. Room dimensions use
metres and the watch parts use millimetres.

[Scenes.swift](Sources/SceneEditors/Scenes.swift) declares the editors using
the models in these apps. Shaker reads the declarations directly. SwiftPM
leaves the authoring directory outside the app targets, so the examples
still build with the pinned release, which predates ShakerEditor.
