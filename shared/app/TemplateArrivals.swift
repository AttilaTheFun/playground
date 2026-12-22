/// Which templates an install that already has projects should gain: those
/// shipped since it last looked. The store keeps the names it has seen
/// (`seenTemplates` in projects.json), so a template's project, once added
/// and then deleted, isn't added again; a fresh install seeds every template
/// and sees them all.
enum TemplateArrivals {
    /// The templates before the store kept a seen list (0.57.1's), taken as
    /// seen by an install from then: it gains those shipped since.
    static let beforeSeenList: [String] = [
        "Counter", "2048", "Hacker News", "Meme Creator", "Pokédex",
        "Date Planner", "Map Explorer", "Floating Menu", "This website",
    ]

    /// What a launch adds. With no index at all (a fresh install), every
    /// template, all seen; with one, even an empty one (every project
    /// deleted), only the arrivals: a list emptied on purpose stays empty
    /// but for templates shipped since.
    static func atLaunch(
        hasIndex: Bool, available: [String], seen: [String]?, projectNames: Set<String>
    ) -> (add: [String], seen: [String]) {
        hasIndex
            ? arrivals(available: available, seen: seen, projectNames: projectNames)
            : (available, available)
    }

    /// `available`: the templates shipped now, in their order. `seen`: the
    /// store's list, nil when its index has none (an install from before the
    /// list). `projectNames`: the projects there are. Answers the templates to
    /// add, in `available`'s order (none that a project already has the name
    /// of), and the seen list to keep (every name seen, old ones included).
    static func arrivals(
        available: [String], seen: [String]?, projectNames: Set<String>
    ) -> (add: [String], seen: [String]) {
        let known = seen ?? beforeSeenList
        let add = available.filter { !known.contains($0) && !projectNames.contains($0) }
        let kept = known + available.filter { !known.contains($0) }
        return (add, kept)
    }
}
