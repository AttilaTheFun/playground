import SwiftUI

#if canImport(Isomer)
import Isomer
#else
private func dayHeadline(_ date: Date) -> String { date.formatted(date: .complete, time: .omitted) }
private func timeOfDay(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
#endif

private let colors: [(name: String, color: Color)] = [
    ("Blue", .blue), ("Green", .green), ("Orange", .orange), ("Red", .red), ("Purple", .purple),
]

struct DatePlannerScreen: View {
    @State private var store = PlannerStore()
    @State private var showingAdd = false

    var body: some View {
        List {
            if let message = store.errorMessage {
                Text(message).foregroundStyle(.red)
            }
            Button("New Event", systemImage: "plus") { showingAdd = true }
            ForEach(store.days) { day in
                Section(dayHeadline(day.id)) {
                    ForEach(day.events) { event in
                        NavigationLink {
                            EventDetailView(store: store, id: event.id)
                        } label: {
                            HStack(spacing: 14) {
                                Circle()
                                    .fill(colors[colors.indices.contains(event.colorIndex) ? event.colorIndex : 0].color)
                                    .frame(width: 12, height: 12)
                                VStack(alignment: .leading) {
                                    Text(event.title)
                                    Text(timeOfDay(event.date)).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
            }
        }
        .navigationTitle("Date Planner")
        .sheet(isPresented: $showingAdd) { EventEditor(store: store, event: nil) }
    }
}

struct EventDetailView: View {
    let store: PlannerStore
    let id: Int
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        Form {
            if let event = store.event(id) {
                Section(event.title) {
                    LabeledContent("Day", value: dayHeadline(event.date))
                    LabeledContent("Time", value: timeOfDay(event.date))
                }
                Button("Edit") { editing = true }
                    .sheet(isPresented: $editing) { EventEditor(store: store, event: event) }
                Button("Delete", role: .destructive) {
                    store.delete(id)
                    dismiss()
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Event")
    }
}

struct EventEditor: View {
    let store: PlannerStore
    let id: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: Date
    @State private var colorIndex: Int

    init(store: PlannerStore, event: PlannerEvent?) {
        self.store = store
        id = event?.id
        _title = State(initialValue: event?.title ?? "")
        _date = State(initialValue: event?.date ?? Date())
        _colorIndex = State(initialValue: event?.colorIndex ?? 0)
    }

    var body: some View {
        Form {
            TextField("Title", text: $title)
            DatePicker("When", selection: $date)
            Picker("Color", selection: $colorIndex) {
                ForEach(colors.indices, id: \.self) { index in
                    Text(colors[index].name).tag(index)
                }
            }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button(id == nil ? "Add Event" : "Save") {
                    store.put(id: id, title: title, date: date, colorIndex: colorIndex)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding()
        .frame(minWidth: 300, minHeight: 240)
    }
}
