import SwiftUI
import UserNotifications

private enum CareKind: String, Codable, CaseIterable {
    case group, steam, grinder, descale, filter

    var title: String {
        switch self {
        case .group: L("Groupe et porte-filtre", "Group and portafilter")
        case .steam: L("Buse vapeur", "Steam wand")
        case .grinder: L("Moulin", "Grinder")
        case .descale: L("Détartrage", "Descaling")
        case .filter: L("Filtre à eau", "Water filter")
        }
    }

    var requestID: String { "cafe.care." + rawValue }
}

private struct CareLog: Codable {
    struct Entry: Identifiable, Codable {
        var id = UUID()
        let kind: CareKind
        let date: Date
    }

    var entries: [Entry] = []
    var thresholds: [String:Int]?
    var reminders: [String: Date] = [:]
}

struct StatsCare: View {
    @AppStorage("cafe.care.v1") private var data = Data()
    @State private var selected = CareKind.group
    @State private var performed = Date()
    @State private var next = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var busy = false
    @State private var failure: String?
    @Environment(Hub.self) private var hub
    let now: Date

    private var log: CareLog {
        (try? JSONDecoder().decode(CareLog.self, from: data)) ?? CareLog()
    }

    private func persist(_ update: (inout CareLog) -> Void) {
        var copy = log
        update(&copy)
        if let result = try? JSONEncoder().encode(copy) { data = result }
    }

    var body: some View {
        let records = log.entries.sorted { $0.date > $1.date }
        let reminder = log.reminders[selected.rawValue]
        VStack(alignment: .leading, spacing: 14) {
            StatsHeading(L("Carnet d’entretien", "Maintenance log"))
            Picker(L("Opération", "Task"), selection: $selected) {
                ForEach(CareKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu).frame(minHeight: 44).disabled(busy)
            .onChange(of: selected) { _, kind in
                failure = nil
                next = log.reminders[kind.rawValue].flatMap { $0 > now ? $0 : nil } ?? Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
            }
            if let last = records.first(where: { $0.kind == selected }) {
                let count = hub.shots.filter { ($0.date ?? .distantPast) > last.date }.count
                Text(L("Dernier entretien", "Last service") + " · " + last.date.formatted(date: .abbreviated, time: .shortened))
                Text(L("\(count) cafés depuis", "\(count) coffees since")).font(.mono(14))
                let goal = log.thresholds?[selected.rawValue] ?? 0
                Stepper(value:Binding(get:{ goal },set:{ value in
                    persist { log in
                        var values = log.thresholds ?? [:]
                        values[selected.rawValue] = value
                        log.thresholds = values
                    }
                }),in:0...1000,step:5) {
                    Text(goal == 0 ? L("Seuil en tasses désactivé","Cup threshold off") : L("Repère à \(goal) cafés","Target at \(goal) coffees"))
                }
                if goal > 0 {
                    ProgressView(value:min(1,Double(count)/Double(goal)))
                    if count >= goal { Label(L("Seuil atteint","Target reached"),systemImage:"bell.fill") }
                }
            }
            DatePicker(L("Effectué le", "Completed"), selection: $performed, in: ...Date())
            Button(L("Ajouter au carnet", "Log service")) {
                let event = CareLog.Entry(kind: selected, date: performed)
                persist { $0.entries.append(event) }
                if let reminder, reminder <= performed { cancelReminder(selected) }
                performed = .now
            }
            .buttonStyle(BoxButtonStyle(filled: true)).disabled(busy)
            StatsHeading(L("Rappel sur cet iPhone", "Reminder on this iPhone"))
            Text(L("Choisis un rappel ponctuel selon ton usage et les consignes du fabricant.",
                   "Choose a one-time reminder based on usage and the manufacturer’s guidance."))
                .font(.footnote).foregroundStyle(Color.mute)
            DatePicker(L("Échéance", "Due"), selection: $next, in: now...).disabled(busy)
            Button(reminder == nil ? L("Programmer", "Schedule") : L("Remplacer", "Update")) {
                schedule(selected, at: next)
            }.buttonStyle(BoxButtonStyle()).disabled(busy || next <= Date())
            if let failure { Text(failure).font(.footnote) }
            ForEach(CareKind.allCases, id: \.self) { kind in
                if let due = log.reminders[kind.rawValue] {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(kind.title).font(.title(16))
                            Text((due <= now ? L("Échu · ", "Due · ") : "") + due.formatted(date: .abbreviated, time: .shortened)).font(.mono())
                        }
                        Spacer()
                        Button { cancelReminder(kind) } label: {
                            Label(L("Retirer le rappel", "Cancel reminder"), systemImage: "bell.slash")
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }.disabled(busy)
                    }
                }
            }
            StatsHeading(L("Historique", "History"))
            if records.isEmpty { Text(L("Aucun entretien enregistré.", "No service recorded.")) }
            ForEach(records) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.kind.title)
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened)).font(.mono())
                    }
                    Spacer()
                    Menu {
                        Button(L("Supprimer cette entrée", "Delete this entry"), role: .destructive) {
                            persist { $0.entries.removeAll { $0.id == entry.id } }
                        }
                    } label: {
                        Label(L("Actions", "Actions"), systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                }
            }
        }
    }

    private func cancelReminder(_ kind: CareKind) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [kind.requestID])
        persist { $0.reminders[kind.rawValue] = nil }
    }

    private func schedule(_ kind: CareKind, at date: Date) {
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let center = UNUserNotificationCenter.current()
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    failure = L("Autorise les notifications de Café dans Réglages.", "Enable Café notifications in Settings.")
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = L("Entretien café", "Coffee maintenance")
                content.body = kind.title
                content.sound = .default
                let time = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: false)
                guard let actual = trigger.nextTriggerDate() else {
                    failure = L("Choisis une heure à venir.", "Choose a future time.")
                    return
                }
                try await center.add(UNNotificationRequest(identifier: kind.requestID, content: content, trigger: trigger))
                persist { $0.reminders[kind.rawValue] = actual }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
