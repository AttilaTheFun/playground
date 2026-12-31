import Foundation
import Isomer
import SwiftUI

@main
struct ShakerWebsite: App {
    var body: some Scene { WindowGroup { Website() } }
}

enum Site {
    static let repository = "https://github.com/AttilaTheFun/shaker"
    static let downloads = repository + "/releases/latest"
    static let light = Color(red: 0.29, green: 0.21, blue: 0.71)
    static let dark = Color(red: 0.73, green: 0.68, blue: 1)
}

struct Website: View {
    @State private var address: SiteAddress?

    var body: some View {
        Group {
            if let address {
                SiteLayout(
                    name: "Shaker", icon: "assets/Shaker-1024.png", repository: Site.repository, address: address,
                    lightAccent: Site.light, darkAccent: Site.dark,
                    modules: SiteCatalog.modules, guides: SiteCatalog.guides, examples: SiteCatalog.examples,
                    introduction: { width, compact in Welcome(site: address, width: width, compact: compact) },
                    media: { side, _ in Showcase(site: address, width: side) },
                    quickStart: { width in Article(site: address, id: "quick-start", width: width) },
                    guide: { id, width in Article(site: address, id: id, width: width) },
                    example: { id, width in Article(site: address, id: id, width: width) },
                    footer: { compact in Footer(site: address, compact: compact) })
            }
        }.onOpenURL { address = SiteAddress($0) }
    }
}

struct Destination: View {
    let label: String
    let url: URL
    var filled: Bool?
    @Environment(\.colorScheme) private var scheme
    init(_ label: String, _ url: URL, filled: Bool? = nil) {
        self.label = label
        self.url = url
        self.filled = filled
    }
    var body: some View {
        let dark = scheme == .dark
        let accent = dark ? Site.dark : Site.light
        return Link(destination: url) {
            if let filled {
                Text(label).font(.system(size: 15, weight: .semibold))
                    .foregroundColor(filled ? (dark ? .black : .white) : accent)
                    .padding(.horizontal, 17).frame(height: 46)
                    .background(Capsule().fill(accent.opacity(filled ? 1 : 0.12)))
            } else {
                Text(label).font(.system(size: 16, weight: .semibold)).foregroundColor(accent)
                    .padding(.vertical, 5)
            }
        }.buttonStyle(.plain)
    }
}

struct Welcome: View {
    let site: SiteAddress
    let width: CGFloat
    let compact: Bool
    var body: some View {
        let size: CGFloat = compact ? min(42, width * 0.118) : min(60, width * 0.135)
        return VStack(alignment: .leading, spacing: 20) {
            Text("Swift apps and 3D scenes.")
                .font(.system(size: size, weight: .bold)).tracking(-size * 0.04)
                .accessibilityAddTraits(.isHeader).accessibilityHeading(.h1)
                .fixedSize(horizontal: false, vertical: true)
            Text(
                "Build a Swift app, animate a 3D scene or remix a game right in your browser. Shaker compiles the Swift on your device."
            )
            .font(.system(size: 18)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Destination("Open Shaker", site.url("app/"), filled: true)
                Destination("Quick Start", site.url("quick-start/"), filled: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 18) {
                    Destination("Orbit guide →", site.url("examples/orbit/"))
                    Destination("Play Slalom →", site.url("play/"))
                }
                Text("Remix links include Swift code. Keep private code out.")
                    .font(.system(size: 14)).lineSpacing(3).opacity(0.76)
                    .fixedSize(horizontal: false, vertical: true)
                Destination("Download native apps ↓", site.url("documentation/downloads/"))
                Text("Write Swift on Mac, iPhone, iPad and Android. Use 3D Studio on Apple devices or in a desktop browser.")
                    .font(.system(size: 14)).lineSpacing(3).opacity(0.76).fixedSize(
                        horizontal: false, vertical: true)
            }
        }.padding(.trailing, compact ? 0 : 32).frame(width: width, alignment: .leading)
    }
}

struct Picture: View {
    let site: SiteAddress
    let file: String
    let label: String
    let width: CGFloat
    var body: some View {
        AsyncImage(url: site.url("assets/" + file + ".webp")) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color(red: 0.11, green: 0.14, blue: 0.19)
        }
        .frame(width: width, height: width * 0.59).clipped().cornerRadius(16)
        .accessibilityLabel(label)
    }
}

struct Showcase: View {
    let site: SiteAddress
    let width: CGFloat
    @State private var selected = Work.orbit
    @Environment(\.colorScheme) private var scheme

    private enum Work: String {
        case orbit = "Orbit", watch = "Watch", room = "Room", ceramics = "Ceramics"

        var picture: (file: String, label: String, path: String) {
            switch self {
            case .orbit:
                ("orbit", "Orbit’s little astronaut waves from a green planet beneath an icy moon.", "examples/orbit/")
            case .watch: ("meridian", "Meridian pocket watch", "examples/meridian/")
            case .room: ("studio", "Sunday afternoon in 3D Studio", "examples/living-room/")
            case .ceramics: ("eclipse", "Eclipse ceramics", "documentation/studio/")
            }
        }
    }

    var body: some View {
        let (file, label, path) = selected.picture
        return VStack(spacing: 12) {
            Link(destination: site.url(path)) {
                Picture(site: site, file: file, label: label, width: width)
            }.buttonStyle(.plain)
            if width < 352 {
                HStack(spacing: 8) { tabs }
                action(path, short: false)
            } else {
                HStack(spacing: 6) {
                    tabs
                    Spacer(minLength: 0)
                    action(path, short: width < 420)
                }
            }
        }.frame(width: width)
    }

    @ViewBuilder private func action(_ path: String, short: Bool) -> some View {
        if selected == .orbit {
            Link(destination: site.url("orbit/")) {
                Text(short ? "Play →" : "Play Orbit →")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(scheme == .dark ? Site.dark : Site.light)
                    .frame(height: 44)
            }.buttonStyle(.plain).accessibilityLabel("Play Orbit")
        } else {
            Destination(short ? "Guide →" : "Explore →", site.url(path))
        }
    }

    @ViewBuilder private var tabs: some View {
        tab(.orbit)
        tab(.watch)
        tab(.room)
        tab(.ceramics)
    }

    private func tab(_ work: Work) -> some View {
        let accent = scheme == .dark ? Site.dark : Site.light
        return Button {
            selected = work
        } label: {
            Text(work.rawValue).font(.system(size: width < 440 ? 13 : 14, weight: .semibold))
                .foregroundColor(accent).padding(.horizontal, width < 440 ? 6 : 12).frame(height: 44)
                .background(Capsule().fill(accent.opacity(selected == work ? 0.14 : 0)))
        }.buttonStyle(.plain)
    }
}

struct Footer: View {
    let site: SiteAddress
    let compact: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Rectangle().fill(Color.primary.opacity(0.17)).frame(height: 1)
            if site.page == .home {
                if compact {
                    VStack(alignment: .leading, spacing: 34) { features }
                } else {
                    HStack(alignment: .top, spacing: 28) { features }
                }
                Destination("Automate Shaker from the command line →", site.url("documentation/automation/"))
                Rectangle().fill(Color.primary.opacity(0.17)).frame(height: 1)
            }
            if compact {
                VStack(alignment: .leading, spacing: 10) { links }
            } else {
                HStack(spacing: 20) { links }
            }
        }.padding(.vertical, 20)
    }
    @ViewBuilder var features: some View {
        feature(
            "projects", "Build a SwiftUI app",
            "Edit Swift and press Run to try your changes. On Mac, connect a local coding agent to the same editor and preview.",
            "Try Counter", "examples/counter/")
        feature(
            "studio", "Model a scene",
            "Arrange reusable pieces of furniture. Change the wood finish in the inspector, frame a shot and export a still or an animated GLB.",
            "Furnish a room", "examples/living-room/")
    }
    func feature(_ image: String, _ title: String, _ text: String, _ link: String, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AsyncImage(url: site.url("assets/" + image + ".webp")) {
                $0.resizable()
            } placeholder: {
                Color.gray.opacity(0.12)
            }
            .aspectRatio(1.5625, contentMode: .fit).cornerRadius(12).accessibilityLabel(title)
            Text(title).font(.system(size: 24, weight: .bold)).tracking(-0.6)
                .accessibilityAddTraits(.isHeader).accessibilityHeading(.h2)
                .fixedSize(horizontal: false, vertical: true)
            Text(text).font(.system(size: 16)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            Destination(link + " →", site.url(path))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder var links: some View {
        Destination("Built with Isomer ↗", site.url("https://attilathefun.github.io/isomer/"))
        Destination("Three ↗", site.url("https://attilathefun.github.io/three/"))
        if !compact { Spacer() }
        Destination("Edit original page", site.url("app/?ISO_SHAKER_TEMPLATE=This%20website"))
        Destination("Releases ↗", site.url(Site.downloads))
    }
}
