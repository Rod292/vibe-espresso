import SwiftUI

@main
struct CafeApp: App {
    @State private var companion = Companion()
    @State private var hub = Hub()
    @State private var assistant = Assistant()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(hub)
                .environment(assistant)
                .id(hub.lang)  // changing the language redraws everything
                .onChange(of: hub.rawJournal) { _, _ in Vault.snapshot(hub) }
                .onChange(of: hub.rawState) { _, _ in companion.update(hub) }

                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { companion.resume(); hub.start() } else if phase == .background { Vault.snapshot(hub); companion.background(hub) }
                }
        }
    }
}

enum Tab: String, CaseIterable {
    case accueil = "Home", cafes = "Coffees", historique = "History", stats = "Stats", assistant = "Assistant"

    var icon: String {
        switch self {
        case .accueil: "cup.and.saucer.fill"
        case .cafes: "bag.fill"
        case .historique: "clock.arrow.circlepath"
        case .stats: "chart.bar.fill"
        case .assistant: "bubble.left.and.bubble.right.fill"
        }
    }

    var title: String {
        switch self {
        case .accueil: L("Accueil", "Home")
        case .cafes: L("Cafés", "Coffees")
        case .historique: L("Historique", "History")
        case .stats: "Stats"
        case .assistant: "Assistant"
        }
    }
}

struct RootView: View {
    // "-tab History" at launch opens a tab directly (used for screenshots).
    @State private var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .accueil
    @State private var lattePhotoRequest: Int?  // timestamp of the shot to photograph, received from the screen's QR code

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .accueil: HomeView(showCoffees: { tab = .cafes }, showHistory: { tab = .historique }) { shot in
                    lattePhotoRequest = shot.t
                    tab = .historique
                }
                case .cafes: CafesView()
                case .historique: HistoryView(photoRequest: $lattePhotoRequest)
                case .stats: StatsView()
                case .assistant: AssistantView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(Color.ink).frame(height: 2)
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.icon).font(.body).accessibilityHidden(true)
                            Text(item.title).font(.title(13)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .foregroundStyle(tab == item ? Color.paper : Color.ink)
                            .background(tab == item ? Color.ink : Color.paper)
                    }
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .foregroundStyle(Color.ink)
        .font(.bodyText())
        .onOpenURL { url in  // cafe://latte?t=<timestamp>
            if url.scheme == "cafe", url.host == "stats" { tab = .stats; return }
            guard url.scheme == "cafe", url.host == "latte",
                  let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value,
                  let t = Int(value) else { return }
            lattePhotoRequest = t
            tab = .historique
        }
    }
}

struct OfflineBanner: View {
    @Environment(Hub.self) private var hub

    private var message: String? {
        if let error = hub.syncError { return error }
        guard !hub.reachable else { return nil }
        let count = hub.pending.count
        if count == 0 { return L("Dial hors ligne. Dernières données reçues.", "Dial offline. Showing saved data.") }
        return L("Dial hors ligne. Modifications en attente · \(count)", "Dial offline. Changes waiting to sync · \(count)")
    }

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.bodyText(14)).foregroundStyle(Color.ink)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading).background(Color.accent)
        }
    }
}

private enum BrewStage: Int, CaseIterable {
    case preparation, extraction, tasting

    var title: String {
        switch self {
        case .preparation: L("Préparer", "Prepare")
        case .extraction: L("Extraire", "Extract")
        case .tasting: L("Déguster", "Taste")
        }
    }
}

struct HomeView: View {
    @Environment(Hub.self) private var hub
    let showCoffees: () -> Void
    let showHistory: () -> Void
    let photograph: (Shot) -> Void
    @State private var settings = false
    @State private var finishedShot: Int?

    private var stage: BrewStage {
        guard hub.reachable, let state = hub.state else { return .preparation }
        if state.mode == "running" { return .extraction }
        if ["shot", "latte"].contains(state.mode), let shot = state.last, finishedShot != shot.t { return .tasting }
        return .preparation
    }

    var body: some View {
        VStack(spacing: 0) {
            MachineHeader(settings: $settings)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    OfflineBanner()
                    if let state = hub.state {
                        if state.mode != "running", let ids = state.milk_candidates { MilkChoice(ids: ids) }
                        if state.coffee != nil || stage != .preparation { StageIndicator(current: stage) }
                        if stage == .extraction {
                            LiveExtraction(state: state)
                        } else {
                            if stage == .preparation {
                                if let coffee = state.coffee {
                                    RecipePanel(coffee: coffee, state: state, edit: showCoffees)
                                } else {
                                    ContentUnavailableView {
                                        Label(L("Choisis un café", "Choose a coffee"), systemImage: "bag")
                                    } actions: {
                                        Button(L("Mes cafés", "My coffees"), action: showCoffees).buttonStyle(BoxButtonStyle(filled: true))
                                    }
                                }
                            }
                            if let shot = state.last {
                                TastingPanel(shot: shot, coffee: state.coffee, featured: stage == .tasting,
                                             showHistory: showHistory, photograph: photograph)
                                if stage == .tasting {
                                    Button(L("Préparer un autre café", "Make another coffee")) { finishedShot = shot.t }
                                        .buttonStyle(BoxButtonStyle(filled: true)).padding(.horizontal, 20)
                                }
                            }
                        }
                    } else if hub.reachable {
                        ProgressView(L("Connexion au Dial…", "Connecting to Dial…")).frame(maxWidth: .infinity).padding(40)
                    } else {
                        ContentUnavailableView {
                            Label(L("Dial introuvable", "Dial not found"), systemImage: "wifi.slash")
                        } actions: {
                            Button(L("Vérifier l’adresse", "Check address")) { settings = true }.buttonStyle(BoxButtonStyle())
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .id(stage)
            .refreshable { await hub.refreshState() }
        }
        .sheet(isPresented: $settings) { AssistantSettings() }
    }
}

private struct MachineHeader: View {
    @Environment(Hub.self) private var hub
    @Binding var settings: Bool

    var body: some View {
        HStack(spacing: 12) {
            Pill(text: hub.reachable ? hub.state?.machineLabel ?? "…" : L("Hors ligne", "Offline"))
            if hub.reachable, let state = hub.state {
                let ready = state.sensors.scale
                Label(ready ? L("Balance prête", "Scale ready") : L("Sans balance", "No scale"),
                      systemImage: ready ? "checkmark.circle.fill" : "minus.circle")
                    .font(.bodyText(14))
                if let time = state.on_since {
                    ViewThatFits(in: .horizontal) {
                        Text(L("depuis ", "since ") + time).font(.mono(11))
                        EmptyView()
                    }
                }
            }
            Spacer(minLength: 0)
            Button { settings = true } label: {
                Label(L("Réglages", "Settings"), systemImage: "gearshape")
                    .labelStyle(.iconOnly).font(.title3).frame(width: 44, height: 44)
            }
        }
        .padding(.leading, 20).padding(.trailing, 10).frame(minHeight: 52)
        Rectangle().fill(Color.ink).frame(height: 2)
    }
}

private struct StageIndicator: View {
    let current: BrewStage

    var body: some View {
        HStack(spacing: 6) {
            ForEach(BrewStage.allCases, id: \.self) { stage in
                let active = stage == current
                VStack(alignment: .leading, spacing: 7) {
                    Text("0\(stage.rawValue + 1) \(stage.title.uppercased())")
                        .font(.mono(12, bold: active)).foregroundStyle(active ? Color.ink : Color.mute)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Rectangle().fill(active ? Color.accent : stage.rawValue < current.rawValue ? .ink : .ink.opacity(0.14))
                        .frame(height: 4)
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 20).padding(.top, 16)
    }
}

private func gramsText(_ grams: Double) -> String {
    fr(grams, grams.rounded() == grams ? 0 : 1) + " g"
}

private struct RecipePanel: View {
    @Environment(Hub.self) private var hub
    let coffee: Coffee
    let state: HubState
    let edit: () -> Void

    private var cue: String {
        if !hub.reachable { return L("Recette enregistrée sur l’iPhone.", "Recipe saved on your iPhone.") }
        if coffee.finished { return L("Il reste moins d’une dose. Choisis un autre sachet.", "Less than one dose left. Pick another bag.") }
        if state.machine == "off" {
            return state.sensors.scale ? L("Allume la machine.", "Switch on the machine.")
                : L("Allume la machine et la balance.", "Switch on the machine and scale.")
        }
        if state.machine == "heating" { return L("Pendant la chauffe, pèse et mouds \(gramsText(coffee.doseOrDefault)).", "While it heats, weigh and grind \(gramsText(coffee.doseOrDefault)).") }
        if !state.sensors.scale { return L("Allume la balance avant de lancer l’extraction.", "Turn on the scale before you brew.") }
        return L("Tasse la mouture, place la tasse et tare la balance. Lance l’extraction.", "Tamp the grounds, place your cup and tare the scale. Start brewing.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    ForEach(["Auto"] + Shot.drinks, id: \.self) { name in
                        Button {
                            Task { await hub.chooseDrink(name) }
                        } label: {
                            if name == state.drink { Label(name, systemImage: "checkmark") }
                            else { Text(name) }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Caps(state.drink == "Auto" ? "Auto · Americano" : (state.drink ?? "Espresso"), color: .ink)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint(L("Changer de boisson", "Change drink"))
                Spacer()
                Text(L("\(state.today) aujourd’hui", "\(state.today) today")).font(.mono(12))
            }
            Button(action: edit) {
                HStack {
                    Text(coffee.name).font(.title(44)).tracking(-1.3).lineLimit(2).minimumScaleFactor(0.65)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 6)
                    Image(systemName: "arrow.up.right").font(.title3)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityHint(L("Ouvrir les cafés", "Open coffees"))
            if !coffee.subtitle.isEmpty { Text(coffee.subtitle).foregroundStyle(Color.mute) }
            if !coffee.aromaList.isEmpty {
                Text(coffee.aromaList.prefix(3).joined(separator: "  ·  ")).font(.title(18))
            }
            if let window = coffee.windowLabel {
                Text(window).font(.mono(12)).foregroundStyle(Color.mute)
            }
        }
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 18)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                BrewNumber(label: L("Mouture", "Grind"), value: coffee.grind.map { marks($0) } ?? "–")
                BrewNumber(label: "Dose", value: fr(coffee.doseOrDefault), unit: "g")
                BrewNumber(label: L("En tasse", "Yield"), value: fr(coffee.targetYield), unit: "g")
            }
            HStack(spacing: 6) {
                Image(systemName: "timer").accessibilityHidden(true)
                Text(L("Objectif", "Target") + " · " + (coffee.target_s.map { fr($0, 0) } ?? "25–30") + " s").font(.mono(13))
                Spacer()
                Text(Grinder.current.name.uppercased() + (coffee.estimated == true ? L(" · ESSAI", " · TRIAL") : "")).font(.mono(12, bold: true))
            }.foregroundStyle(Color.paper.opacity(0.8))
        }
        .padding(.horizontal, 20).padding(.vertical, 16).foregroundStyle(Color.paper).background(Color.ink)
        VStack(alignment: .leading, spacing: 12) {
            if let value = coffee.sensitivity, let n = coffee.sensitivity_n {
                Text(L("≈ \(fr(value)) s par cran · \(n) comparaisons", "≈ \(fr(value)) s per mark · \(n) comparisons")).font(.mono(12))
            }
            Label(cue, systemImage: coffee.finished ? "exclamationmark.circle" : "arrow.right.circle.fill")
                .font(.title(18)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                StockBar(fill: coffee.fill, color: coffee.isLow ? .accent : .ink, height: 10).frame(maxWidth: 110)
                Text("\(gramsText(coffee.stock ?? 0)) · \(coffee.cupsLeft) dose\(coffee.cupsLeft == 1 ? "" : "s")")
                    .font(.mono(13))
                Spacer(minLength: 0)
            }
        }.padding(20)
        Rectangle().fill(Color.ink).frame(height: 2)
    }
}

private struct LiveExtraction: View {
    let state: HubState
    private var target: Double? { state.coffee?.targetYield }
    private var measured: Double? { state.sensors.scale ? state.live.yield_g : nil }

    private var cue: String {
        guard let measured else { return L("En attente de pesée. Vérifie la balance.", "Waiting for a reading. Check the scale.") }
        guard let target else { return L("Suis le poids sur la balance.", "Watch your scale.") }
        if state.live.dripping == true { return L("Attends les dernières gouttes", "Wait for the final drops") }
        if measured >= target { return L("Poids cible atteint", "Target weight reached") }
        if let stop = state.live.stop_g, stop > 0 {
            return measured >= stop ? L("Coupe la pompe", "Stop the pump") : L("Arrêt conseillé vers \(fr(stop)) g", "Aim to stop at \(fr(stop)) g")
        }
        return L("Vise \(gramsText(target)) sur la balance.", "Aim for \(gramsText(target)) on your scale.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps(state.coffee?.name ?? L("En cours", "In progress"))
            Text(cue).font(.title(29))
        }.padding(20)

        VStack(alignment: .leading, spacing: 20) {
            BrewNumber(label: L("En tasse", "In cup"), value: measured.map { fr($0) } ?? "–", unit: "g", size: 96)
            if let target, target > 0 {
                ProgressView(value: min(1, max(0, (measured ?? 0) / target)))
                    .tint(.accent).accessibilityLabel(L("Poids cible", "Target weight"))
            }
            HStack(spacing: 16) {
                BrewNumber(label: L("Temps", "Time"), value: state.live.shot_s.map { fr($0) } ?? "–", unit: "s")
                BrewNumber(label: L("Débit", "Flow"), value: state.live.flow_gs.map { fr($0) } ?? "–", unit: "g/s")
            }
        }
        .padding(20).foregroundStyle(Color.paper).background(Color.ink)
        VStack(alignment: .leading, spacing: 8) {
            Caps(L("Temps cible", "Target time"))
            Text((state.coffee?.target_s.map { fr($0, 0) } ?? "25–30") + " s").font(.title(24))
            Text(L("Les mesures sont décalées de quelques instants. Fie-toi à la balance pour arrêter l’extraction.", "Readings are slightly delayed. Use the scale to decide when to stop."))
                .foregroundStyle(Color.mute)
        }.padding(20)
    }
}

private struct TastingPanel: View {
    @Environment(Hub.self) private var hub
    let shot: Shot
    let coffee: Coffee?
    let featured: Bool
    let showHistory: () -> Void
    let photograph: (Shot) -> Void
    @State private var removing: Shot?

    private var advice: String? {
        guard let coffee, coffee.id == shot.c, shot.y != nil else { return nil }
        if shot.partial == true {
            return L("Vérifie le poids en tasse avant d’ajuster la mouture.", "Check the yield before changing your grind.")
        }
        guard coffee.grind == shot.g, coffee.doseOrDefault == shot.d,
              shot.target_s == coffee.target_s, (shot.target_y ?? coffee.targetYield) == coffee.targetYield else { return nil }
        if let y = shot.y, abs(y - coffee.targetYield) > coffee.targetYield * 0.2 { return nil }
        if shot.verdict != 0, let next = shot.ng, next != shot.g {
            return shot.advice + " · \(Grinder.current.name) " + marks(next)
        }
        return shot.advice
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Caps(L("Dernier shot", "Last shot"))
                if let date = shot.date {
                    Text(date.formatted(Date.FormatStyle(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated,
                                                        time: .shortened).locale(Lang.locale))).font(.mono(12))
                }
                Spacer(minLength: 0)
                Button(L("Tout voir", "See all"), action: showHistory).font(.mono(12, bold: true)).frame(minHeight: 44)
            }
            Text([shot.drink, shot.n].compactMap { $0 }.joined(separator: " · ")).font(.title(featured ? 30 : 22))
            if featured && shot.isMilkDrink {
                Text(L("Fais mousser le lait, verse-le et photographie ton motif.", "Steam the milk, pour and photograph your design."))
            } else if featured && shot.drink == "Americano" {
                Text(L("Ajoute l’eau chaude à ton goût.", "Top up with hot water to taste."))
            }
            HStack(alignment: .top, spacing: 12) {
                BrewNumber(label: L("Temps", "Time"), value: shot.s.map { fr($0) } ?? "–", unit: "s")
                BrewNumber(label: L("En tasse", "Yield"), value: shot.y.map { fr($0) } ?? "–", unit: "g")
                if let y = shot.y, let dose = shot.d, dose > 0 {
                    BrewNumber(label: "Ratio", value: "1:" + fr(y / dose))
                }
            }
            if let weights = shot.w, weights.count > 1 {
                ExtractionPlot(shot: shot, compact: !featured).padding(.vertical, 6)
            }
            if let advice {
                Label(advice, systemImage: shot.verdict == 0 && shot.partial != true ? "checkmark.circle.fill" : "info.circle")
                    .font(.title(17)).fixedSize(horizontal: false, vertical: true)
            }
            ShotRating(shot: shot)
            TasteControl(shot: shot)
            HStack {
                Button { photograph(shot) } label: {
                    Label(L("Photo", "Photo"), systemImage: "camera")
                }.buttonStyle(BoxButtonStyle(filled: shot.isMilkDrink))
                Spacer()
                Button { removing = shot } label: {
                    Label(L("Corriger", "Correct"), systemImage: "arrow.uturn.backward")
                }.buttonStyle(BoxButtonStyle())
            }
            .confirmationDialog(L("Ce n’était pas un café ?", "Was this a false detection?"),
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { selected in
                Button(L("Supprimer ce shot", "Delete this shot"), role: .destructive) {
                    Task { await hub.delete(selected) }
                }
            } message: { selected in
                let bag = selected.n ?? L("sachet", "bag")
                Text(L("Le Dial rendra la dose à \(bag) si le sachet existe encore.", "The Dial will return the dose to \(bag) if the bag still exists."))
            }
        }
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 16)
    }
}
