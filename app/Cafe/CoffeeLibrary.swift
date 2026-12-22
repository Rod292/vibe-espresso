import SwiftUI

struct TasteControl: View {
    @Environment(Hub.self) private var hub
    let shot: Shot

    var body: some View {
        let key = String(shot.t)
        let current = hub.tastings[key] ?? Tasting()
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                ForEach(Taste.allCases, id: \.self) { taste in
                    Button { hub.tastings[key, default: Tasting()].taste = taste } label: {
                        if current.taste == taste { Label(taste.title, systemImage: "checkmark") }
                        else { Text(taste.title) }
                    }
                }
                if current.taste != nil {
                    Button(L("Effacer le ressenti", "Clear taste")) { hub.tastings[key]?.taste = nil }
                }
            } label: {
                HStack {
                    Label(current.taste?.title ?? L("Comment était la tasse ?", "How was your cup?"), systemImage: "mouth")
                        .font(.bodyText(16))
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            if current.taste != nil || !current.notes.isEmpty {
                TextField(L("Arômes ressentis, texture…", "Flavours you noticed, texture…"), text: Binding(
                    get: { hub.tastings[key]?.notes ?? "" },
                    set: { hub.tastings[key, default: Tasting()].notes = String($0.prefix(240)) }
                ), axis: .vertical)
                .font(.bodyText(16)).padding(12).background(Color.ink.opacity(0.055))
            }
        }.foregroundStyle(Color.ink)
    }
}

private func euros(_ amount: Double) -> String { money(amount) }
private func translatedMethod(_ method: String) -> String {
    switch method {
    case "Filter": L("Filtre", "Filter")
    case "French Press": L("Piston", "French Press")
    default: method
    }
}

struct CoffeeLibrary: View {
    @Environment(Hub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @State private var method = "Americano"
    @State private var search = ""
    @State private var selectedMonth = 0
    @AppStorage("monthlyBeanBudget") private var limit = 0.0
    @State private var editingBudget = false
    @State private var newLimit = ""

    private var matched: [Coffee] {
        hub.allBags.filter { c in
            search.isEmpty || [c.name, c.roaster, c.origin, c.region, c.aromas, c.process, c.variety]
                .compactMap { $0 }.joined(separator: " ").localizedStandardContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.isEmpty {
                        recommendation
                        budget
                    }
                    Caps(L("Tous les cafés", "All coffees") + " · \(matched.count)").padding(20)
                    ForEach(matched) { coffee in
                        NavigationLink { CoffeeRecord(coffee: coffee) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(coffee.name).font(.title(22))
                                    if !coffee.aromaList.isEmpty {
                                        Text(coffee.aromaList.prefix(3).joined(separator: " · ")).font(.bodyText(15))
                                    }
                                    Text(summary(coffee)).font(.mono(12)).foregroundStyle(Color.mute)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.padding(.horizontal, 20).padding(.vertical, 16)
                                .overlay(alignment: .top) { Rectangle().frame(height: 1) }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if matched.isEmpty { Text(L("Aucun café trouvé.", "No coffee found.")).padding(20) }
                }
            }.navigationTitle(L("Bibliothèque", "Library")).navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, prompt: L("Café, origine, arôme…", "Coffee, origin, aroma…"))
                .toolbar { Button(L("Fermer", "Close")) { dismiss() } }
        }.tint(.ink).foregroundStyle(Color.ink)
    }

    private func summary(_ coffee: Coffee) -> String {
        var parts = [coffee.archived == true ? L("Archivé", "Archived") : "\(Int(coffee.stock ?? 0)) g"]
        parts.append("\(hub.shots.filter { $0.c == coffee.id }.count) shots")
        if let score = hub.score(coffee) { parts.append(fr(score) + "/5") }
        return parts.joined(separator: " · ")
    }

    private var recommendation: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Caps(L("Pour un", "For a"), color: .paper)
                Menu {
                    ForEach(Shot.drinks + ["Filter", "French Press"], id: \.self) { value in
                        Button(translatedMethod(value)) { method = value }
                    }
                } label: {
                    Label(translatedMethod(method), systemImage: "chevron.down").font(.title(19))
                        .frame(minHeight: 44)
                }.tint(.white)
            }
            if let pick = hub.recommendedBag(for: method) {
                NavigationLink { CoffeeRecord(coffee: pick) } label: {
                    HStack {
                        Text(pick.name).font(.title(32))
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                }.buttonStyle(.plain)
                Text((hub.score(pick, method: method).map { L("Ton avis", "Your score") + " · " + fr($0) + "/5" })
                     ?? (pick.aromaList.isEmpty ? L("Suggestion selon le profil disponible.", "Suggested from the available profile.") : pick.aromaList.prefix(3).joined(separator: " · ")))
                    .font(.bodyText(15))
            } else {
                Text(L("Renseigne les arômes ou note tes tasses pour obtenir un conseil.", "Add aromas or rate your cups for a suggestion.")).font(.bodyText())
            }
            if !hub.preferredAromas.isEmpty {
                Text(L("Tes cafés préférés évoquent ", "Your favourites feature ") + hub.preferredAromas.joined(separator: " · ")).font(.bodyText(15))
            }
            if let again = hub.buyAgain {
                Divider().overlay(Color.paper)
                Text(L("À racheter", "Buy again") + " · " + again.name).font(.mono(14, bold: true))
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Color.paper).background(Color.ink)
    }

    private var budget: some View {
        let date = Calendar.current.date(byAdding: .month, value: selectedMonth, to: .now) ?? .now
        let month = hub.shots.filter { $0.date.map { Calendar.current.isDate($0, equalTo: date, toGranularity: .month) } ?? false }
        let costs = month.compactMap { hub.beanCost($0) }
        let total = costs.reduce(0,+)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Caps(L("Grains", "Beans") + " · " + date.formatted(.dateTime.month(.abbreviated).year().locale(Lang.locale)))
                Spacer()
                Button { selectedMonth -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel(L("Mois précédent", "Previous month"))
                Button { selectedMonth += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(selectedMonth == 0).accessibilityLabel(L("Mois suivant", "Next month"))
            }
            Button {
                newLimit = limit > 0 ? fr(limit, 2) : ""
                editingBudget = true
            } label: {
                Label(limit > 0 ? L("Budget mensuel · ", "Monthly budget · ") + euros(limit)
                      : L("Fixer un budget mensuel", "Set a monthly budget"), systemImage: "slider.horizontal.3")
                    .font(.mono(13, bold: true)).frame(minHeight: 44)
            }.alert(L("Budget mensuel de grains", "Monthly bean budget"), isPresented: $editingBudget) {
                TextField(Lang.currency, text: $newLimit).keyboardType(.decimalPad)
                Button(L("Enregistrer", "Save")) {
                    if let amount = Double(newLimit.replacingOccurrences(of: ",", with: ".")), (0...100000).contains(amount) { limit = amount }
                }.disabled(!(0...100000).contains(Double(newLimit.replacingOccurrences(of: ",", with: ".")) ?? -1))
                if limit > 0 { Button(L("Retirer le plafond", "Remove limit"), role: .destructive) { limit = 0 } }
                Button(L("Annuler", "Cancel"), role: .cancel) {}
            }
            if limit > 0 {
                ProgressView(value: min(total, limit), total: limit).tint(total > limit ? Color.accent : .ink)
                if total > limit { Text(L("Dépassement · ", "Over budget · ") + euros(total-limit)).font(.mono(13)) }
            }
            if !costs.isEmpty {
                Text(euros(total)).font(.doto(46))
                Text(euros(total / Double(costs.count)) + L(" par tasse · ", " per cup · ") + "\(costs.count)/\(month.count) " + L("prix connus", "priced shots")).font(.mono(13))
            } else {
                Text(month.isEmpty ? L("Aucun café ce mois-ci.", "No shots this month.") : L("Indique le prix du sachet pour calculer le coût des grains.", "Enter a bag price to see bean costs.")).font(.bodyText(15))
            }
        }.padding(.horizontal, 20).padding(.vertical, 12).background(Color.ink.opacity(0.045))
    }
}

private struct CoffeeRecord: View {
    @Environment(Hub.self) private var hub
    let coffee: Coffee
    var body: some View {
        let history = hub.shots.filter { $0.c == coffee.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Caps([coffee.roaster, coffee.origin, coffee.region].compactMap { $0 }.joined(separator: " · "))
                Text(coffee.name).font(.title(36))
                if !coffee.aromaList.isEmpty {
                    Caps(L("Arômes annoncés", "Roaster notes"))
                    Text(coffee.aromaList.joined(separator: " · ")).font(.title(21))
                }
                Text([coffee.variety, coffee.process, coffee.altitude, coffee.roast_level, coffee.bean_size].compactMap { $0 }.joined(separator: " · "))
                if coffee.acidity != nil || coffee.body != nil || coffee.sweetness != nil {
                    HStack {
                        if let value = coffee.acidity { Text(L("Acidité", "Acidity") + " " + fr(value,0) + "/5") }
                        if let value = coffee.body { Text(L("Corps", "Body") + " " + fr(value,0) + "/5") }
                        if let value = coffee.sweetness { Text(L("Douceur", "Sweetness") + " " + fr(value,0) + "/5") }
                    }.font(.mono(13))
                }
                if let label = coffee.windowLabel {
                    Text(label + " · " + L("repère", "guide") + " J+\(coffee.windowDays.0)–\(coffee.windowDays.1)").font(.mono(13))
                }
                Text(coffee.recommendedMethods.map(translatedMethod).joined(separator: " · ")).font(.mono(14, bold: true))
                if let preferences = hub.preferredAromas.first, coffee.aromaList.contains(where: { $0.localizedCaseInsensitiveCompare(preferences) == .orderedSame }) {
                    Text(L("Parmi tes arômes favoris · ", "One of your favourites · ") + preferences).font(.bodyText(15))
                }
                if let price = coffee.doseCost { Text(euros(price) + L(" par dose", " per dose")) }
                Divider()
                Caps("Espresso")
                Text("\(Grinder.current.name) \(marks(coffee.grind ?? Grinder.current.start)) · \(fr(coffee.doseOrDefault)) g → \(fr(coffee.targetYield)) g · \(coffee.target_s.map { fr($0,0) } ?? "25–30") s")
                if let grams = coffee.filter_g, let ml = coffee.filter_ml {
                    Caps(L("Filtre", "Filter"))
                    Text("\(fr(grams)) g · \(fr(ml,0)) ml" + (coffee.filter_s.map { " · \(fr($0,0)) s" } ?? ""))
                }
                if let notes = coffee.notes, !notes.isEmpty { Text(notes) }
                if let source = coffee.source, let url = URL(string: source), url.scheme == "https" {
                    Link(L("Voir la fiche du torréfacteur", "View roaster page"), destination: url).underline()
                }
                if let similar = hub.allBags.filter({ $0.id != coffee.id && coffee.similarity(to: $0) >= 2 })
                    .max(by: { coffee.similarity(to: $0) < coffee.similarity(to: $1) }) {
                    Text(L("Profil proche · ", "Similar profile · ") + similar.name).font(.title(18))
                }
                Divider()
                Caps(L("Tes dégustations", "Your tastings") + " · \(history.count)")
                ForEach(history) { shot in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(shot.drink + " · " + (shot.date?.formatted(date: .abbreviated, time: .omitted) ?? "—")).font(.title(18))
                        Text(shot.summary).font(.mono(13))
                        if let taste = hub.tastings[String(shot.t)] { Text(taste.summary) }
                        ShotRating(shot: shot)
                    }
                    Divider()
                }
            }.font(.bodyText()).frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }
}
