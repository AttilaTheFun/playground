import Foundation
import Observation

struct PlannerEvent: Identifiable, Codable, Equatable {
    let id: Int
    var title: String
    var date: Date
    var colorIndex: Int

    enum CodingKeys: String, CodingKey {
        case id, title, date
        case colorIndex = "color"
    }
}

@Observable final class PlannerStore {
    private(set) var events: [PlannerEvent] = []
    private var nextID = 1
    private(set) var errorMessage: String?
    private let file: URL

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("example_application/planner.json")) {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                events = try decoder.decode([PlannerEvent].self, from: Data(contentsOf: file))
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            events = Self.starters()
        }
        nextID = (events.map(\.id).max() ?? 0) + 1
    }

    struct Day: Identifiable {
        let id: Date
        let events: [PlannerEvent]
    }

    var days: [Day] {
        let calendar = Calendar.current
        let sorted = events.sorted { $0.date < $1.date }
        let grouped = Dictionary(grouping: sorted) { calendar.startOfDay(for: $0.date) }
        return grouped.map { Day(id: $0.key, events: $0.value) }.sorted { $0.id < $1.id }
    }

    func event(_ id: Int) -> PlannerEvent? { events.first { $0.id == id } }

    func put(id: Int?, title: String, date: Date, colorIndex: Int) {
        let event = PlannerEvent(id: id ?? nextID, title: title, date: date, colorIndex: colorIndex)
        if let index = events.firstIndex(where: { $0.id == id }) {
            events[index] = event
        } else {
            events.append(event)
            nextID += 1
        }
        save()
    }

    func delete(_ id: Int) {
        events.removeAll { $0.id == id }
        save()
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(events)
            #if os(WASI)
            // The browser's virtual filesystem has no temporary-file support.
            try data.write(to: file)
            #else
            try data.write(to: file, options: .atomic)
            #endif
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func starters() -> [PlannerEvent] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func event(_ id: Int, _ title: String, day: Int, hour: Int, minute: Int = 0, color: Int) -> PlannerEvent {
            let offset = DateComponents(day: day, hour: hour, minute: minute)
            return PlannerEvent(id: id, title: title, date: calendar.date(byAdding: offset, to: today) ?? today,
                                colorIndex: color)
        }
        return [
            event(1, "Kickoff sync", day: 0, hour: 9, minute: 30, color: 0),
            event(2, "Design review", day: 0, hour: 14, color: 2),
            event(3, "Release planning", day: 2, hour: 11, color: 1),
            event(4, "Team dinner", day: 4, hour: 19, color: 4),
        ]
    }
}
