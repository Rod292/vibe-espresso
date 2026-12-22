import SwiftUI
import ActivityKit
import UserNotifications
import AppIntents

struct MilkChoice: View {
    @Environment(Hub.self) private var hub
    let ids: [Int]
    var body: some View {
        VStack(alignment:.leading, spacing:10) {
            Label(L("Quelle tasse a reçu le lait ?", "Which cup got milk?"),systemImage:"drop.fill").font(.title(20))
            ForEach(hub.shots.filter { ids.contains($0.t) }) { shot in
                Menu {
                    ForEach(Shot.drinks,id:\.self) { name in
                        Button(name) { Task { await hub.correctDrink(shot,to:name) } }
                    }
                } label: {
                    HStack {
                        Text(Date(timeIntervalSince1970:Double(shot.t)),style:.time).monospacedDigit()
                        Text(shot.n ?? shot.drink)
                        Spacer()
                        Image(systemName:"chevron.down")
                    }.frame(minHeight:44)
                }
            }
        }.padding().background(Color.accent.opacity(0.13))
        .task(id:ids) { await hub.refreshShots() }
    }
}

struct CompanionSettings: View {
    @AppStorage("cafe.live") var live = true
    @AppStorage("cafe.notify") var notify = false
    @State private var denied = false
    var body: some View {
        Section {
            Toggle(L("Extraction sur l’écran verrouillé", "Lock screen extraction"),isOn:$live)
            Toggle(L("Machine prête et stock bas", "Ready and low stock alerts"),isOn:$notify)
                .onChange(of:notify) { _,enabled in
                    guard enabled else { return }
                    Task {
                        denied = (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) != true
                        if denied { notify = false }
                    }
                }
            if denied { Text(L("Autorise les notifications dans Réglages.", "Allow notifications in Settings.")) }
        } footer: {
            Text(L("Ouvre Café pour suivre la chauffe et le début du shot. iOS limite le suivi en arrière-plan.", "Open Café to monitor warm-up and the start of the shot. iOS limits background updates."))
        }
    }
}

@MainActor final class Companion {
    private var previous: String?
    private var activity: Activity<Brew>?
    private var last: Brew.ContentState?
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private var expiration: Task<Void,Never>?
    func resume() {
        expiration?.cancel()
        if backgroundID != .invalid { UIApplication.shared.endBackgroundTask(backgroundID); backgroundID = .invalid }
    }
    func background(_ hub:Hub) {
        guard activity != nil || previous == "heating" else { hub.stop(); return }
        backgroundID = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in hub.stop(); self?.finish(); self?.resume() }
        }
        expiration = Task {
            try? await Task.sleep(for:.seconds(50))
            guard !Task.isCancelled else { return }
            hub.stop(); finish(); resume()
        }
    }
    func finish() {
        let old = Activity<Brew>.activities
        activity = nil; last = nil
        Task { for a in old { await a.end(nil,dismissalPolicy:.immediate) } }
    }
    func update(_ hub:Hub) {
        guard let s = hub.state else { return }
        let prefs = UserDefaults.standard
        if prefs.bool(forKey:"cafe.notify") {
            if previous == "heating", s.machine == "ready" {
                alert("warm",L("Chauffe terminée · vérifie la température", "Warm-up finished · check the temperature"))
            }
            if let bag = s.coffee {
                let key = "low-\(bag.id)"
                if bag.isLow && !prefs.bool(forKey:key) {
                    alert(key,"\(bag.name) · \(bag.cupsLeft) doses")
                    prefs.set(true,forKey:key)
                } else if !bag.isLow && prefs.bool(forKey:key) { prefs.removeObject(forKey:key) }
            }
        }
        previous = s.machine
        guard s.mode == "running", let c = s.coffee, prefs.object(forKey:"cafe.live") as? Bool != false,
              ActivityAuthorizationInfo().areActivitiesEnabled else {
            if activity != nil || !Activity<Brew>.activities.isEmpty { finish() }
            return
        }
        let value = Brew.ContentState(grams:s.sensors.scale ? s.live.yield_g.map { Int($0.rounded()) } : nil,seconds:Int(s.live.shot_s ?? 0))
        guard last != value else { return }
        last = value
        let content = ActivityContent(state:value,staleDate:.now.addingTimeInterval(4))
        if let activity { Task { await activity.update(content) } }
        else {
            finish()
            activity = try? Activity.request(attributes:Brew(name:c.name,goal:Int(c.targetYield.rounded()),english:Lang.en),content:content)
        }
    }
    private func alert(_ key:String,_ text:String) {
        let content = UNMutableNotificationContent()
        content.title = "Café"; content.body = text; content.sound = .default
        UNUserNotificationCenter.current().add(.init(identifier:key,content:content,trigger:nil))
    }
}
struct CoffeeStatus: AppIntent {
    static var title: LocalizedStringResource = "Check my coffee"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let hub = Hub()
        guard let url = URL(string:"http://\(hub.host)/api/state") else { throw URLError(.badURL) }
        let response = try await URLSession.shared.data(for: URLRequest(url:url,timeoutInterval:5))
        let s = try JSONDecoder().decode(HubState.self,from:response.0)
        let english = Locale.preferredLanguages.first?.hasPrefix("en") ?? (s.lang == "en")
        let message = s.coffee.map { bag in
            let count = bag.cupsLeft
            let supply = english ? "\(count) serving\(count == 1 ? "" : "s") left" : "\(count) dose\(count == 1 ? "" : "s") restante\(count == 1 ? "" : "s")"
            let grind = bag.grind.map { value in
                let number = value.formatted(.number.locale(Locale(identifier:english ? "en" : "fr")))
                return english ? " Grind setting \(number)." : " Mouture \(number)."
            } ?? ""
            return "\(bag.name), \(supply).\(grind)"
        } ?? (english ? "No coffee selected." : "Aucun café sélectionné.")
        return .result(dialog:"\(message)")
    }
}
struct CoffeeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:CoffeeStatus(),phrases:["How many coffees do I have left in \(.applicationName)?", "Check my grind in \(.applicationName)"],shortTitle:"My coffee",systemImageName:"cup.and.saucer.fill")
    }
}
