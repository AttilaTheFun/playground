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
            Text("A sketchbook in Swift.")
                .font(.system(size: size, weight: .bold)).tracking(-size * 0.04)
                .accessibilityAddTraits(.isHeader).accessibilityHeading(.h1)
                .fixedSize(horizontal: false, vertical: true)
            Text(
                "Open Examples in Shaker. Choose a puzzle to run, edit a vase in 3D Studio or explore the Swift code behind a pocket watch."
            )
            .font(.system(size: 18)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Destination("Open Shaker", site.url("app/"), filled: true)
                Destination("Quick Start", site.url("quick-start/"), filled: false)
            }
            Destination("Download native apps ↓", site.url("documentation/downloads/"))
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
    @State private var selected = Work.watch
    @Environment(\.colorScheme) private var scheme

    private enum Work: String {
        case watch = "Watch", room = "Room", ceramics = "Ceramics"

        var picture: (file: String, label: String, path: String) {
            switch self {
            case .watch: ("meridian", "Meridian, a gold pocket watch with its gears exposed", "examples/meridian/")
            case .room: ("studio", "Sunday afternoon, a furnished living room in 3D Studio", "examples/living-room/")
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
            if width < 330 {
                HStack(spacing: 8) { tabs }
                Destination("Explore →", site.url(path))
            } else {
                HStack(spacing: 6) {
                    tabs
                    Spacer(minLength: 0)
                    Destination("Explore →", site.url(path))
                }
            }
        }.frame(width: width)
    }

    @ViewBuilder private var tabs: some View {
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

struct TypeStudy: View {
    @State private var tracking: CGFloat = 0
    private let ink = Color(red: 0.11, green: 0.145, blue: 0.20)

    var body: some View {
        Color(red: 0.979, green: 0.969, blue: 0.935)
            .aspectRatio(1.5625, contentMode: .fit)
            .overlay(
                VStack(spacing: 16) {
                    Text("River")
                        .font(.system(size: 60, weight: .bold, design: .serif))
                        .tracking(tracking).foregroundColor(ink)
                    HStack(spacing: 4) {
                        setting("Tight", -3)
                        setting("Natural", 0)
                        setting("Loose", 6)
                    }
                }
            ).cornerRadius(12)
    }

    private func setting(_ label: String, _ value: CGFloat) -> some View {
        Button {
            tracking = value
        } label: {
            Text(label).font(.system(size: 14, weight: .semibold))
                .foregroundColor(ink).padding(.horizontal, 10).frame(height: 44)
                .background(Capsule().fill(ink.opacity(tracking == value ? 0.12 : 0)))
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
            "Set type in motion",
            "Try tight or loose spacing above. In Living Typography, drag a floating shape through a page and watch the words flow around it.",
            "Explore Living Typography", "examples/typography/"
        ) {
            TypeStudy()
        }
        feature(
            "Furnish a room",
            "Inspect the vase in 3D Studio. Open the Swift source to see how the books and coffee cup move with the table.",
            "Explore Sunday afternoon", "examples/living-room/"
        ) {
            AsyncImage(url: site.url("assets/studio.webp")) {
                $0.resizable()
            } placeholder: {
                Color.gray.opacity(0.12)
            }
            .aspectRatio(1.5625, contentMode: .fit).cornerRadius(12)
            .accessibilityLabel("A teal sofa and coffee table in 3D Studio")
        }
    }
    func feature<Media: View>(
        _ title: String, _ text: String, _ link: String, _ path: String, @ViewBuilder media: () -> Media
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            media()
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
        Destination("Site source ↗", site.url(Site.repository + "/tree/main/web/splash_web_application"))
        Destination("Releases ↗", site.url(Site.downloads))
    }
}
