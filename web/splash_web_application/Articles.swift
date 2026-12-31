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

    func template(_ name: String) -> some View {
        Destination(
            "Open " + name + " in Shaker",
            site.url("app/?ISO_SHAKER_TEMPLATE=" + name.replacingOccurrences(of: " ", with: "%20")), filled: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if id == "quick-start" { start } else if site.page == .documentation { guide } else { example }
        }.frame(width: width, alignment: .leading)
    }

    @ViewBuilder var start: some View {
        heading("Quick Start", true)
        paragraph(
            "Use Shaker in your browser without installing a toolchain. The Swift compiler runs on your device. The first build downloads the compiler and can take longer."
        )
        heading("Remix a game")
        paragraph(
            "Open Slalom in your browser. Start a run and drag to steer. Tap Remix, change the gate width from 92 to 240 and tap Run. Your score carries over."
        )
        Destination("Play and remix Slalom →", site.url("play/"), filled: true)
        paragraph("A share link includes your entire Swift file. Review the source for private information before sending it.")
        Destination("How sharing works →", site.url("examples/slalom/"))
        heading("1. Run a SwiftUI project")
        paragraph(
            "Open Counter and choose Run. Tap the button to change the number. If you already have a project named Counter, Shaker opens your copy."
        )
        template("Counter")
        heading("2. Change the button")
        paragraph(
            "Use the pencil to open the editor and find the button in CounterScreen. Replace its action with this one and run the project again. Each tap now adds five."
        )
        code(
            """
            Button("Tap me") {
                count += 5
            }
            .buttonStyle(.borderedProminent)
            """)
        heading("3. Open a 3D scene")
        paragraph(
            "Choose 3D Studio in the project sidebar on iPhone, iPad, Mac or desktop web. Open Watch from the scene menu. Press Play and scrub the timeline to see how the gears turn."
        )
        Destination("Explore Meridian →", site.url("examples/meridian/"))
        Destination("Download the native apps →", site.url("documentation/downloads/"))
    }

    @ViewBuilder var guide: some View {
        switch id {
        case "projects":
            heading("Swift projects", true)
            paragraph(
                "Choose a template from the project sidebar. A project holds Swift source, and folders keep related projects together. Run builds the current project to WebAssembly and displays it with Isomer."
            )
            heading("Edit and run")
            paragraph(
                "Open Counter and choose the pencil. Change the greeting in CounterScreen, press Run and try the button. Return to the editor to make another change. Compiler errors point to the source to fix."
            )
            template("Counter")
            heading("Work with an agent")
            paragraph(
                "On Mac, choose Shaker → Settings → MCP Setup. Allow editing and preview, then open a Swift file. In the ChatGPT Mac app, open Settings → MCP servers → Add server. Choose STDIO, copy the command and argument from Shaker, then save and restart the connection. Try asking for a reset button beside the counter."
            )
            heading("Keep your work")
            paragraph(
                "Web projects live in your current browser profile. Export a copy before clearing site data or changing browsers. Native apps keep their own projects."
            )
            Destination("Moving from Playground →", site.url("documentation/downloads/"))
            Destination("Explore 3D Studio →", site.url("documentation/studio/"))
        case "studio":
            heading("3D Studio", true)
            paragraph(
                "Choose 3D Studio from the project sidebar. On iPhone, open the inspector to switch between the object list, details and materials."
            )
            Picture(site: site, file: "eclipse", label: "Glazed vessels in the Studio viewport", width: width)
            heading("Choose a subject")
            paragraph(
                "Choose Open and select a scene. Drag in Orbit to turn around it, or use Pan to reframe it. Select an object in the viewport or hierarchy and choose Focus."
            )
            heading("Edit a version")
            paragraph(
                "Use Move, Rotate or Scale and drag a colored axis. Adjust the selected material in the inspector. Undo reverses a drag. Save a version before experimenting, and export a project file to keep a copy outside the browser."
            )
            Destination("Open Shaker", site.url("app/"), filled: true)
            Destination("Animate and export →", site.url("documentation/animation/"))
        case "animation":
            heading("Animation and export", true)
            paragraph(
                "Open Watch in 3D Studio and press Play. Follow camera moves through the scene with the shot. Orbit to inspect the gear train from a fixed viewpoint, then choose Follow camera to return."
            )
            heading("Choose a format")
            paragraph(
                "Export a Shaker project to keep editable scene data. Use GLB for portable geometry, materials and animation. Use PNG for a still. For offline work, the command-line tool can render several angles from the same project."
            )
            Destination("Inspect the animated watch →", site.url("examples/meridian/"))
            Destination("glTF export details ↗", site.url(Site.repository + "/blob/main/docs/gltf.md"))
        case "automation":
            heading("Headless workflows", true)
            paragraph(
                "Scripts and coding agents can create and validate documents, inspect meshes, simulate impacts and export assets without opening a window. Commands write JSON to standard output and return a nonzero exit status on failure."
            )
            heading("Build from a checkout")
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
                "Open the macOS disk image and drag Shaker into Applications. The iPhone, iPad and Mac apps include 3D Studio.")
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
        }
    }

    @ViewBuilder var example: some View {
        switch id {
        case "slalom":
            heading("Slalom", true)
            paragraph(
                "Ski between the flags using a finger or the arrow keys. The browser compiles the Swift on your device. You can play, inspect the code and make a copy without signing in."
            )
            Destination("Play and remix Slalom →", site.url("play/"), filled: true)
            heading("Make the gates wider")
            paragraph(
                "Start a run, clear the first gate and tap Remix. Near the top of Main.swift, change the gate width from 92 to 240."
            )
            code(
                """
                func gateWidth() -> Float {
                    return 240
                }
                """)
            paragraph(
                "Tap Run to continue with your score. If an edit fails to compile, tap Play to return to the last working version."
            )
            heading("Share your version")
            paragraph(
                "Choose Share and review the source before copying the link. It contains the entire Swift file. Anyone with the link can read it, play from the start and remix their own copy. Later edits leave earlier links unchanged."
            )
            paragraph(
                "Keep private information out of shared code. Some messaging apps shorten long links. Use Save to keep a copy of Main.swift."
            )
            source("Examples/Slalom/Main.swift")
        case "orbit":
            heading("Orbit", true)
            paragraph(
                "Leap between tiny planets and bring six voices home to restore the lost chord. Play in a browser with WebGPU."
            )
            Destination("Play Orbit →", site.url("orbit/"), filled: true)
            heading("Fly to Frost")
            paragraph(
                "Choose Begin flight, then tap Jump or press Space to leave Meadow. Coast to Frost without steering. After landing, drag Move toward the bell or use WASD until you hear a new voice and see Jump to Tide."
            )
            heading("Give your jump a brake")
            paragraph(
                "Choose Edit → Swift. In Gravity.swift, replace return 0 inside gravityV1 with this code."
            )
            code(
                """
                return airborne * energy
                    * 5.0 * (12.0 - speed)
                    / (12.0 + speed)
                """)
            paragraph(
                "Choose Apply, then Done. Jump from a beacon, release Jump and tap it again in the air. Below 12 m/s you get a push. Above 12 m/s the same tap brakes your approach. Try holding forward as you fly."
            )
            paragraph(
                "A compiler error leaves your last working code running. Choose Undo in the Swift editor to go back."
            )
            heading("Share your remix")
            paragraph(
                "After applying your edit, choose Copy link in the Swift editor. If you’re flying, open it with Edit → Swift. Anyone with the link can read all of Gravity.swift and your inspector changes. They can review the code and choose Play remix or Original."
            )
            heading("Edit a copy in Shaker")
            paragraph(
                "While flying on this site, choose Edit → Swift → Open in Shaker, then Create Copy in the new tab. Or download Swift ZIP from Orbit and choose + → Open Orbit ZIP… in Shaker. Each route opens a separate browser copy at Gravity.swift."
            )
            paragraph(
                "Choose Run Product beside Orbit. Shaker rechecks the saved Swift files before opening the bundled game with your Gravity.swift and inspector settings. Review the edits and choose Play remix when prompted. For changes to other game files, unzip the Swift ZIP and build Examples/Package.swift with SwiftPM."
            )
            heading("Share a flight")
            paragraph(
                "On the web, pause and open Theater. Move the playhead to a jump, then choose Export → Copy replay link. The link includes the whole flight and opens at the playhead. Copy at the end to start at the beginning."
            )
            paragraph(
                "For a file, choose Export → Replay file. Choose Open replay on the title screen and select the .orbit file. Replays contain only flight inputs. Watching a shared flight or choosing Play here leaves Continue untouched. Export your new take to keep it."
            )
            paragraph(
                "Orbit can reopen flights up to five minutes long. Files can be up to 1,000,000 bytes. If the URL fragment exceeds 16,384 characters, use Replay file."
            )
            source("Examples/Orbit/Abilities/Gravity.swift")
        case "meridian":
            heading("Meridian", true)
            Picture(site: site, file: "meridian", label: "Open gold watch with a visible gear train", width: width)
            paragraph(
                "From 3D Studio choose Open, then Watch. Scrub the 12-second clip. The balance oscillates at 2.5 Hz and the escape wheel advances half a tooth on each beat."
            )
            heading("Use the Swift packages")
            paragraph(
                "In a Swift package with ShakerExamples, ShakerDocument and ShakerGLTF, sample the pose or export the animation."
            )
            code(
                """
                import ShakerExamples
                import ShakerDocument
                import ShakerGLTF

                let clip = PocketWatch.clip()
                let watch = Document(PocketWatch.scene(), animation: clip)
                let pose = try watch.pose(at: 1.8)
                let glb = try GLTF.binary(watch.scene, animation: clip)
                """)
            source("Sources/ShakerExamples/PocketWatch.swift")
        case "living-room":
            heading("Sunday afternoon", true)
            Picture(site: site, file: "studio", label: "The furnished living room in Shaker", width: width)
            paragraph(
                "Choose Open, then Living room in 3D Studio. Select a chair and change its finish. The armrests, cushions and frame are individual parts."
            )
            heading("Import Furniture")
            paragraph(
                "With the Furniture, ShakerScene and ShakerMaterials products in a Swift package, arrange components in metres on the XZ plane."
            )
            code(
                """
                import Furniture
                import ShakerScene
                import ShakerMaterials

                let corner = Scene("Reading corner") {
                    Chair(timber: .walnut, upholstery: .cognac)
                    FloorLamp().positioned([-0.7, 0, -0.2])
                    CoffeeTable().positioned([0.2, 0, 0.94])
                }
                """)
            source("Sources/ShakerExamples/LivingRoom.swift")
        case "countertop":
            heading("Countertop", true)
            paragraph(
                "Open Vase in 3D Studio. Press Play to knock the vase off the counter. Return to Start, change the breaking energy in the inspector and play it again."
            )
            heading("Give an object mass")
            paragraph(
                "In a Swift package, import Physics and Destruction to attach these behaviors independently. Omit the last modifier to keep the vase intact."
            )
            code(
                """
                import ShakerScene
                import Physics
                import Destruction

                func fragile(_ vase: Node) -> Node {
                    vase.physical(mass: 0.65)
                        .destructible(energy: 0.61, pieces: 9)
                }
                """)
            source("Sources/ShakerExamples/Countertop.swift")
        case "counter":
            heading("Counter", true)
            paragraph("Try the SwiftUI view below. Its state belongs to the view, so each tap updates the label.")
            CounterScreen().frame(height: 180).background(Color.gray.opacity(0.1)).cornerRadius(16)
            template("Counter")
            source("shared/sample_sources/Counter.swift")
        case "typography":
            heading("Living Typography", true)
            paragraph(
                "Drag the orb across the text to watch the lines reflow. Open the project to see how it measures and lays out text around a moving shape."
            )
            template("Living Typography")
            source("shared/sample_sources/LivingTypography.swift")
        case "2048":
            heading("2048", true)
            paragraph(
                "Swipe to slide the tiles and merge matching numbers. Open the project and trace how a gesture changes the board and updates the score."
            )
            template("2048")
            source("shared/sample_sources/Game2048.swift")
        default:
            heading("This website", true)
            paragraph(
                "Experiment with the original Shaker landing page as a single SwiftUI file. Change the headline or the counter and run your own version. The full site uses Isomer’s shared navigation and documentation browser."
            )
            template("This website")
            source("web/splash_web_application/Splash.swift")
        }
        if id == "meridian" || id == "living-room" || id == "countertop" {
            Destination("Open Shaker", site.url("app/"), filled: true)
        }
    }
}
