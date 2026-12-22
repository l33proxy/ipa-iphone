import RouteCore
import SwiftUI

struct ScheduleView: View {
    @ObservedObject var model: AppModel
    @State private var draft: Plan?
    @State private var calendarDay = Date()
    @State private var showCalendar = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Schedules can start while RoutePilot is open and the screen is awake. When the app is closed or the phone is locked, tap the reminder and launch the route.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Toggle("Calendar overview", isOn: $showCalendar.animation())
                    if showCalendar {
                        DatePicker("Day", selection: $calendarDay, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                        let calendar = Calendar.current
                        let start = calendar.startOfDay(for: calendarDay)
                        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
                        occurrenceRows(from: start, until: end, limit: 30)
                    }
                }
                Section("Upcoming sessions") {
                    let now = Date()
                    occurrenceRows(from: now, until: now.addingTimeInterval(30 * 86400), limit: 8)
                }
                Section("Schedules") {
                    if model.data.plans.isEmpty { Text("No schedules yet").foregroundStyle(.secondary) }
                    ForEach(model.data.plans) { plan in
                        HStack {
                            Button {
                                draft = plan
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(plan.name)
                                    Text(plan.timeZone).font(.caption).foregroundStyle(.secondary)
                                    if model.data.plans.contains(where: { plan.conflicts(with: $0) }) {
                                        Label("Schedule conflict", systemImage: "exclamationmark.triangle").font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                            .buttonStyle(.borderless)
                            Toggle("Enable \(plan.name)", isOn: Binding(get: { plan.enabled }, set: { value in
                                model.modify { library in
                                    if let index = library.plans.firstIndex(where: { $0.id == plan.id }) {
                                        library.plans[index].enabled = value
                                    }
                                }
                            }))
                            .labelsHidden()
                        }
                    }
                    .onDelete { indices in model.modify { $0.plans.remove(atOffsets: indices) } }
                }
                Section("Session history") {
                    if model.data.history.isEmpty { Text("No sessions recorded").foregroundStyle(.secondary) }
                    ForEach(model.data.history.prefix(30)) { session in
                        VStack(alignment: .leading) {
                            Text(session.title)
                            Text("\(session.result) · \(session.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Schedule")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New schedule", systemImage: "plus.circle") {
                        if let route = model.data.routes.first {
                            draft = Plan(name: route.name + " test", routeID: route.id)
                        }
                    }
                    .disabled(model.data.routes.isEmpty)
                }
            }
            .onChange(of: model.requestedPlan, initial: true) { _, id in
                if let id {
                    draft = model.data.plans.first { $0.id == id }
                    model.requestedPlan = nil
                }
            }
        }
        .sheet(item: $draft) { plan in PlanEditor(model: model, draft: plan) }
    }

    @ViewBuilder private func occurrenceRows(from start: Date, until end: Date, limit: Int) -> some View {
        let rows = model.data.plans.flatMap { plan in
            plan.occurrences(from: start, through: end).map { Occurrence(plan: plan, range: $0) }
        }.sorted { $0.range.start < $1.range.start }.prefix(limit)
        if rows.isEmpty { Text("No enabled sessions in this period").foregroundStyle(.secondary) }
        ForEach(Array(rows)) { row in
            Button { draft = row.plan } label: {
                VStack(alignment: .leading) {
                    Text(row.plan.name)
                    Text(row.range.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                         row.range.end.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct Occurrence: Identifiable {
        let plan: Plan
        let range: DateInterval
        var id: String { "\(plan.id)-\(range.start.timeIntervalSince1970)" }
    }
}

private struct PlanEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: Plan
    @State private var recurring = false
    @State private var zoneFilter = ""
    @State private var confirmOverlap = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Session") {
                    TextField("Schedule name", text: $draft.name)
                    Picker("Saved route", selection: $draft.routeID) {
                        ForEach(model.data.routes) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Enabled", isOn: $draft.enabled)
                    Picker("Launch", selection: Binding(get: { draft.launchMode ?? .reminder }, set: { draft.launchMode = $0 })) {
                        Text("Reminder").tag(PlanLaunchMode.reminder)
                        Text("Preview while app is open").tag(PlanLaunchMode.foregroundPreview)
                        Text("iPhone GPS while app is open").tag(PlanLaunchMode.foregroundDevice)
                    }
                    Toggle("Repeat weekly", isOn: $recurring)
                        .onChange(of: recurring) { _, value in
                            if value && draft.weekdays.isEmpty { draft.weekdays = [2] }
                            if !value { draft.weekdays = [] }
                        }
                }
                Section("Time") {
                    TextField("Find time zones", text: $zoneFilter)
                    Picker("Time zone", selection: $draft.timeZone) {
                        ForEach(zones, id: \.self) { Text($0).tag($0) }
                    }
                    if recurring {
                        DatePicker("Start", selection: timeBinding(\.startMinute), displayedComponents: .hourAndMinute)
                        DatePicker("End", selection: timeBinding(\.endMinute), displayedComponents: .hourAndMinute)
                        ForEach(1...7, id: \.self) { day in
                            Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: Binding(
                                get: { draft.weekdays.contains(day) },
                                set: { enabled in
                                    if enabled { draft.weekdays.insert(day) } else { draft.weekdays.remove(day) }
                                }))
                        }
                        if draft.endMinute < draft.startMinute { Text("Ends the next day.").font(.caption) }
                    } else {
                        DatePicker("Start", selection: $draft.onceStart)
                        DatePicker("End", selection: $draft.onceEnd)
                    }
                }
                .environment(\.timeZone, TimeZone(identifier: draft.timeZone) ?? .current)
                Section {
                    Button("Launch saved route now") { model.startPlan(draft); dismiss() }
                        .disabled(!valid || model.playing || model.busy || model.restoreNeeded)
                }
            }
            .navigationTitle("Test schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if model.data.plans.contains(where: { draft.conflicts(with: $0) }) {
                            confirmOverlap = true
                        } else { save() }
                    }.disabled(!valid)
                }
            }
            .confirmationDialog("This schedule overlaps another enabled session.", isPresented: $confirmOverlap) {
                Button("Save overlapping schedule", action: save)
                Button("Cancel", role: .cancel) {}
            }
        }
        .onAppear { recurring = draft.recurring }
    }

    private var zones: [String] {
        let filtered = TimeZone.knownTimeZoneIdentifiers.filter { zoneFilter.isEmpty || $0.localizedCaseInsensitiveContains(zoneFilter) }
        return Array(Set(filtered + [draft.timeZone])).sorted()
    }

    private var valid: Bool {
        draft.valid && !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && recurring == draft.recurring
    }

    private func timeBinding(_ key: WritableKeyPath<Plan, Int>) -> Binding<Date> {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: draft.timeZone) ?? .current
        let reference = Date(timeIntervalSince1970: 1_720_000_000)
        return Binding(get: {
            let minutes = draft[keyPath: key]
            return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: reference) ?? reference
        }, set: { date in
            let components = calendar.dateComponents([.hour, .minute], from: date)
            draft[keyPath: key] = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        })
    }

    private func save() {
        model.modify { library in
            if let index = library.plans.firstIndex(where: { $0.id == draft.id }) { library.plans[index] = draft }
            else { library.plans.append(draft) }
        }
        dismiss()
    }
}
