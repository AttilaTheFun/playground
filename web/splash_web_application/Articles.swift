import Foundation
import SwiftUI

struct Article: View {
    let site: SiteAddress
    let id: String
    let width: CGFloat
    @Environment(\.colorScheme) private var scheme

    func heading(_ text: String, _ page: Bool = false) -> some View {
        let size: CGFloat = page ? (width < 440 ? 29 : 38) : 23
        return Text(text).font(.system(size: size, weight: .bold)).tracking(-size * 0.025)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader).accessibilityHeading(page ? .h1 : .h2)
    }

    func paragraph(_ text: String) -> some View {
        Text(text).font(.system(size: 17)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
    }

    func code(_ text: String, shell: Bool = false) -> some View {
        (shell ? Text(verbatim: text) : SwiftHighlighter.text(text, dark: scheme == .dark))
            .font(.system(size: 14, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.13)))
    }

    func source(_ path: String) -> some View {
        Destination("View source on GitHub ↗", site.url(Site.repository + "/blob/main/" + path))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if id == "quick-start" { start } else if site.page == .documentation { guide } else { example }
        }.frame(width: width, alignment: .leading)
    }

    @ViewBuilder var start: some View {
        heading("Quick Start", true)
        paragraph(
            "Change the instructions under a puzzle board and see your words in the running app. Use the Examples package in Shaker’s web app. The first build downloads the Swift compiler and runs it on your device."
        )
        Destination("Open Shaker", site.url("app/"), filled: true)
        heading("1. Pick a product")
        paragraph(
            "Open Examples in the sidebar. If you removed it, choose Project Options → Open Examples. Use Choose Product to select 2048, then choose Run Product. Look for the caption below the board and press Stop to return to the editor."
        )
        heading("2. Change the caption")
        paragraph(
            "Choose Files in the sidebar and open Sources/Game2048/Game2048.swift. Find “Swipe the board to merge tiles.” and replace that line with the following SwiftUI view."
        )
        code(#"Text("Match two tiles to double their value.")"#)
        paragraph(
            "The browser saves your changes automatically. Choose Run Product again and look for your new caption. To see a preview beside the code, open App.swift in the same folder and choose Preview next to #Preview."
        )
        heading("3. Keep a copy")
        paragraph(
            "Choose Download Swift ZIP before you clear browser data or switch computers. Unzip it and look for Package.swift. That file describes what to build and where to find the code you just changed."
        )
        Destination("How a Swift package fits together →", site.url("documentation/projects/"))
        Destination("Explore the examples →", site.url("examples/"))
    }

    @ViewBuilder var guide: some View {
        switch id {
        case "projects":
            heading("Swift packages", true)
            paragraph(
                "Open Examples in Shaker. In the sidebar, Content lists visual editors and products. Switch to Files to browse Package.swift, the source folders, resources and tests. Expand Package.swift to inspect the declared dependencies."
            )
            Destination("Open Shaker", site.url("app/"), filled: true)
            heading("Follow a product to its sources")
            paragraph(
                "Start in Package.swift, the package manifest. A product names something you can build. A target groups the files that make it. The 2048 product uses a target named Game2048."
            )
            code(#".executable(name: "2048", targets: ["Game2048"])"#)
            paragraph(
                "Open Sources/Game2048/App.swift to find the app’s entry point. Follow Game2048Screen to Game2048.swift to edit the board. Choose 2048 when you run it. The Preview button beside a #Preview declaration uses that file’s target, even if you selected another product to run."
            )
            source("Examples/Package.swift")
            heading("Choose how to edit")
            paragraph(
                "Editor.swift tells Shaker which editors and navigator to offer for a document. Examples uses a content navigator. For a file tree and source editor, a package can use this configuration."
            )
            code(
                """
                import ShakerEditorDescription

                let editors = EditorConfiguration(
                    editors: [.source],
                    navigator: .files
                )
                """)
            paragraph(
                "Keep Editor.swift beside Package.swift, outside the source targets. If you leave .source out of the editor list, the browser opens a gallery of visual documents. Choose Configure Editors to reopen Editor.swift."
            )
            source("Examples/Editor.swift")
            heading("Make a Creative Album")
            paragraph(
                "Choose New Project and select Creative Album. You can edit it offline. To build it independently, open the package in Xcode or run swift test. SwiftPM fetches the Shaker version in Package.swift on the first build."
            )
            paragraph(
                "Open Daybreak to crop an image, Chime to edit a sound or Sun Ring to change a 3D model. Choose Creative Album with Swift Source when you want to edit the code too."
            )
            paragraph(
                "Choose New Media to start with a gradient, a tone or a resource in your target. In another package, declare ShakerEditor and ShakerMedia on the same target and enable .image or .audio in Editor.swift."
            )
            paragraph(
                "Apply Crop commits a single image edit. Freeze keeps the effects and saves their result. Unfreeze lets you adjust them again. Flatten replaces the recipe with the result and leaves the original file in the package."
            )
            Destination("Creative Album setup ↗", site.url(Site.repository + "/blob/main/docs/creative-projects.md"))
            heading("Design a board and a mounting plate")
            paragraph(
                "Choose New Project, then Design Workshop. In Signal Indicator, drag the resistor and switch between PCB and Schematic. Export the drawing, parts list and netlist. In Mounting Plate, change the dimensions or hole spacing, then export STL and DXF in millimetres."
            )
            Destination("Design Workshop guide ↗", site.url(Site.repository + "/blob/main/docs/design-workshop.md"))
            heading("Bring a package into the browser")
            paragraph(
                "Project Options → Open… copies Swift files from a folder. Use Open Swift ZIP… for an archive from Shaker that includes resources. The browser keeps its own editable copy, up to 2,048 files and 16 MiB."
            )
            heading("Build in the browser")
            paragraph(
                "Choose Run Product to open a SwiftUI app or a terminal for a command. For a library, choose Build and then Download Library. The browser can compile local targets together and read bundled resources. It uses an embedded SDK and does not fetch arbitrary package dependencies."
            )
            heading("Build outside Shaker")
            paragraph(
                "You can edit scenes in the browser. To run LivingRoom, PocketWatch and FallingVase with their Metal views, download the Swift ZIP and open Package.swift in Xcode on a Mac."
            )
            paragraph(
                "On a Mac with Swift 6.2 or later, open a terminal in the Examples folder and run these commands. The first build fetches the package dependencies."
            )
            code("swift run LivingRoom\nswift test", shell: true)
            Destination("Explore Sunday afternoon →", site.url("examples/living-room/"))
        case "studio":
            heading("3D Studio", true)
            paragraph(
                "Open Examples in Shaker. In the sidebar, choose Content → Falling Vase. The editor reads the model from Swift, so you can change its shape without running the physics simulation."
            )
            Picture(site: site, file: "eclipse", label: "Glazed vessels in the Studio viewport", width: width)
            heading("Move the vase")
            paragraph(
                "Select the vase in the view or the object menu. Choose Focus, then drag to orbit. Choose Move G, select X and drag across the view to move the vase along that axis. Undo reverses the drag."
            )
            heading("Find the edit in Swift")
            paragraph(
                "Adjust height in the inspector. Choose Open With → Swift Source to see the new value in Countertop.swift. Reopen Falling Vase and choose Open With → Show Declaration to find the #Editor line in Scenes.swift. The numbered control beside it reopens 3D Studio."
            )
            code(#"#Editor("Falling Vase") { Countertop.scene() }"#)
            source("Examples/Sources/SceneEditors/Scenes.swift")
            heading("See the whole scene")
            paragraph(
                "Open Living Room or Pocket Watch in Content. Hide context shows just the editable pieces. Show context brings back read-only parts from a saved pose. If you change the surrounding scene code, Shaker may hide an outdated pose."
            )
            paragraph(
                "The browser saves edits to your copy of the Swift source. Choose Done, then Download Swift ZIP to take the package with you."
            )
            Destination("Open Shaker", site.url("app/"), filled: true)
            Destination("Animate and export →", site.url("documentation/animation/"))
        case "animation":
            heading("Animation and export", true)
            paragraph(
                "Use Content → Pocket Watch to edit the case in 3D Studio. To play the animation, choose Download Swift ZIP, expand the archive on a Mac and open Package.swift in Xcode. Run PocketWatch on a Mac with Metal."
            )
            heading("Follow the movement")
            paragraph(
                "Pause the shot and drag the timeline. Turn off Follow camera to hold the camera still while the movement continues. Turn it back on to see the camera pass over the dial."
            )
            heading("Keep the source")
            paragraph(
                "A Swift ZIP includes the editable package. To export a scene as GLB or render a PNG from a scene file, use the separate command-line tools."
            )
            Destination("Headless workflows →", site.url("documentation/automation/"))
            Destination("Inspect the animated watch →", site.url("examples/meridian/"))
            Destination("glTF export details ↗", site.url(Site.repository + "/blob/main/docs/gltf.md"))
        case "automation":
            heading("Headless workflows", true)
            paragraph(
                "Scripts and coding agents can create and validate documents, inspect meshes, simulate impacts and export assets without opening a window. Commands write JSON to standard output and return a nonzero exit status on failure."
            )
            heading("Build from a Shaker checkout")
            code("swift build -c release --product shaker\nexport PATH=\"$PWD/.build/release:$PATH\"", shell: true)
            heading("Break a vase")
            code(
                """
                shaker create countertop -o start.shaker
                shaker validate start.shaker
                shaker inspect start.shaker --path vase --geometry
                shaker simulate start.shaker --push vase --steps 120 -o after.shaker
                shaker export after.shaker -o fragments.glb
                """, shell: true)
            Destination("Command-line guide ↗", site.url(Site.repository + "/blob/main/docs/automation.md"))
        default:
            heading("Native apps", true)
            paragraph(
                "Download the latest published release and expand Assets. Choose the file for your platform. The earlier releases are named Playground."
            )
            Destination("Download from GitHub ↗", site.url(Site.downloads), filled: true)
            heading("Mac")
            paragraph(
                "Open the macOS disk image and drag Shaker into Applications.")
            heading("iPhone and iPad")
            paragraph(
                "Choose the iOS IPA. Re-sign it with your Apple ID to install on your device. The simulator archive is for Xcode."
            )
            heading("Android")
            paragraph("Open the Android APK on your device and follow the installer prompts.")
            heading("Moving from Playground")
            paragraph(
                "Shaker installs alongside Playground. On desktop, Shaker can copy your projects. On the web, open Shaker in the same browser profile on the same site. Keep your originals. The new iOS and Android apps do not automatically import Playground projects."
            )
            Destination("Open the web app →", site.url("app/"))
            heading("Licenses")
            Destination("Shaker Folio font license and other notices", site.url("ShakerThirdPartyNotices.txt"))
        }
    }

    @ViewBuilder var example: some View {
        switch id {
        case "meridian":
            heading("Meridian", true)
            Picture(site: site, file: "meridian", label: "Open gold watch with a visible gear train", width: width)
            paragraph(
                "Run the PocketWatch product from Examples on a Mac with Metal. The minute hand barely moves during this twelve-second shot. Watch the balance wheel instead. The escapement advances five times a second."
            )
            heading("Hold the camera still")
            paragraph(
                "In the running app, turn off Follow camera and scrub the timeline to inspect the movement. Turn it back on to see the camera pass over the dial."
            )
            code(
                """
                var scene = try Self.film.pose(Self.watch, at: time)
                if !follow { scene.camera = Self.watch.camera }
                """)
            heading("Change the shot")
            paragraph(
                "In PocketWatch.swift, find film(). The four camera keys are at 0, 4, 8 and 12 seconds. Change the time of the second key from 4 to 2 and run again. The camera reaches its first close-up in half the time."
            )
            source("Examples/Sources/PocketWatch/PocketWatch.swift")
            Destination("See how the gears move ↗", site.url(Site.repository + "/blob/main/Examples/Sources/PocketWatch/WatchTrain.swift"))
        case "living-room":
            heading("Sunday afternoon", true)
            Picture(site: site, file: "studio", label: "The furnished living room in Shaker", width: width)
            paragraph(
                "Choose Content → Living Room to inspect the tabletop. In Files, open Sources/LivingRoom/LivingRoom.swift. The table, books, vase and espresso cup share one parent named Coffee and books. The table itself belongs to a larger group called Conversation area."
            )
            heading("Move the table")
            paragraph(
                "Find table.rotated in LivingRoom.swift. Change the first coordinate from −0.058 to 0.18. Coordinates are in metres, so this moves the group almost 24 centimetres along the X axis."
            )
            code(
                """
                table.rotated(-0.11)
                    .positioned([0.18, 0.013, -0.192])
                """)
            paragraph(
                "Run LivingRoom on a Mac with Metal. Drag to turn the camera and zoom in on the table. The books and cup have kept their places. To move just the cup, find the espresso node inside table."
            )
            source("Examples/Sources/LivingRoom/LivingRoom.swift")
        case "countertop":
            heading("Countertop", true)
            paragraph(
                "Choose Content → Falling Vase to edit the model in 3D Studio. Run the FallingVase product on a Mac with Metal, change Push and press Play. Drag the timeline through the moment the vase hits the floor."
            )
            heading("Change the breaking point")
            paragraph(
                "In Countertop.swift, the physical modifier sets the mass, bounce and friction. The next line controls the energy needed to fracture the vase. Double that value from 0.61 to 1.22 and repeat the same push."
            )
            code(
                """
                .physical(mass: 0.65, bounce: 0.14, friction: 0.38)
                .destructible(energy: 1.22, pieces: 9)
                """)
            source("Examples/Sources/FallingVase/Countertop.swift")
            Destination("Try the command-line simulation →", site.url("documentation/automation/"))
        case "typography":
            heading("Living Typography", true)
            paragraph(
                "Open LivingTypography in Examples. Drag the orb across the article and watch the text split around it. Choose Edit text to replace the article with your own."
            )
            heading("Try a different headline")
            paragraph(
                "Find the title in LivingTypography.swift and add the tracking modifier after its font. The value controls the space between letters. Try −1 for a tighter setting, or 3 for a more open title."
            )
            code(".tracking(3)")
            heading("Leave more space")
            paragraph(
                "In LivingTypography.swift, find the call to Reflow inside spread. Change radius + 10 to radius + 20. The extra clearance pushes words farther away from the orb."
            )
            source("Examples/Sources/LivingTypography/LivingTypography.swift")
        case "meme-creator":
            heading("Meme Creator", true)
            paragraph(
                "Choose a background and type a caption. Drag the words over the photo, rotate them, then choose Center caption. Notice which settings stay the same."
            )
            heading("Set a starting angle")
            paragraph(
                "In MemeCreatorScreen.swift, change the initial rotation from 0.0 to −12.0. Run MemeCreator again. Follow rotation from the slider to rotationEffect to see how one value drives both views."
            )
            source("Examples/Sources/MemeCreator/MemeCreatorScreen.swift")
        case "map-explorer":
            heading("Map Explorer", true)
            paragraph(
                "Choose MapExplorer and Run Product. Choose Places → Ferry Building and zoom out to see the route to Alcatraz Island. The browser uses the DOM renderer for maps and needs a connection to load OpenStreetMap tiles."
            )
            heading("Frame the bay")
            paragraph(
                "Find Viewpoint in MapExplorerScreen.swift. Change the initial zoom from 11.5 to 10.5 for a wider view. The landmarks, ferry coordinates and park outline live together in Place."
            )
            source("Examples/Sources/MapExplorer/MapExplorerScreen.swift")
        case "date-planner":
            heading("Date Planner", true)
            paragraph(
                "In DatePlanner, add an event for today, then move it to tomorrow. Look in PlannerStore.swift to see how the event keeps its identity while changing groups."
            )
            heading("Follow the edit")
            paragraph(
                "The put method updates an existing event by ID or creates a new one. The planner sorts the events by date and groups them by the start of each day. Follow save to find the JSON file."
            )
            source("Examples/Sources/DatePlanner/PlannerStore.swift")
        case "hacker-news":
            heading("Hacker News", true)
            paragraph(
                "HackerNews requests the top story IDs, then fetches the stories in parallel. A story can arrive first even if it ranks last. How does the feed keep them in order?"
            )
            heading("Make a shorter front page")
            paragraph(
                "In Feed.swift, change ids.prefix(30) to ids.prefix(10). Run the app with a network connection. In News.items, each task returns the story’s original index so the feed can restore its place."
            )
            source("Examples/Sources/HackerNews/Feed.swift")
        case "pokedex":
            heading("Pokédex", true)
            paragraph(
                "Pokedex combines a list from PokéAPI with a collection saved on the device. Search for a name and mark the games where you’ve caught it."
            )
            heading("Search by prefix")
            paragraph(
                "In Models.swift, find filter in PokemonListModel. Try matching only names that start with the query. Compare a few searches using the middle letters of a name."
            )
            code("all.filter { $0.name.lowercased().hasPrefix(query.lowercased()) }")
            source("Examples/Sources/Pokedex/Models.swift")
        case "2048":
            heading("2048", true)
            paragraph(
                "In Examples, choose 2048. Look in Sources/Game2048 for the code that slides the tiles. Drag a little way, then release. Try again with a longer swipe."
            )
            heading("Follow a move")
            paragraph(
                "In Game2048.swift, plan calculates which tiles would move and how many points they would earn. The drag uses movingIDs for the preview. Follow move to see when the score changes."
            )
            source("Examples/Sources/Game2048/Game2048.swift")
            Destination("Edit the caption in Quick Start →", site.url("quick-start/"))
        case "slalom":
            heading("Slalom", true)
            paragraph(
                "Open the Slalom product in Examples. Drag to steer between the flags. Every gate you pass adds to your score and makes the descent a little faster."
            )
            heading("Make the gates wider")
            paragraph(
                "In Sources/Slalom/Course.swift, change gateWidth from 92 to 148. Run Slalom again and see how far you can ski. To change the starting pace, try lowering downhillSpeed from 178 to 150."
            )
            code(
                """
                func gateWidth() -> Float { return 148 }
                func downhillSpeed() -> Float { return 150 }
                """)
            source("Examples/Sources/Slalom/Course.swift")
        default:
            EmptyView()
        }
        Destination("Open Shaker", site.url("app/"), filled: true)
        Destination("How to build the examples →", site.url("documentation/projects/"))
    }
}
