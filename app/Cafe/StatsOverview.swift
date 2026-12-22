import SwiftUI
import Charts

struct StatsOverview: View {
    @Environment(Hub.self) private var hub
    @Binding var period: StatsPeriod
    let now: Date
    @State private var chosen: Int?

    var body: some View {
        let start = period.start(on: now)
        let shots = hub.shots.filter { shot in
            guard let date = shot.date else { return false }
            return date >= start && date <= now
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                ForEach(StatsPeriod.allCases, id: \.self) { item in
                    Button { period = item } label: {
                        Text(item.title).font(.mono(14, bold: true)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(period == item ? Color.paper : Color.ink)
                            .background(period == item ? Color.ink : Color.paper)
                    }.accessibilityAddTraits(item == period ? .isSelected : [])
                }
            }.overlay(Rectangle().strokeBorder(lineWidth: 1.5).allowsHitTesting(false))

            if shots.isEmpty {
                ContentUnavailableView(L("Aucun café sur cette période", "No coffee in this period"), systemImage: "cup.and.saucer")
            } else {
                StatsVolume(shots: shots, start: start, now: now)
                StatsQuality(shots: shots, chosen: $chosen)
                StatsRanking(shots: shots)
            }
            StatsCosts(shots: shots, now: now)
        }
    }
}

private struct StatsVolume: View {
    let shots: [Shot]
    let start: Date
    let now: Date

    var body: some View {
        let cal = Calendar.current
        let first = start == .distantPast ? shots.compactMap(\.date).min() ?? now : start
        let count = cal.dateComponents([.day], from: cal.startOfDay(for: first), to: now).day ?? 0
        let unit: Calendar.Component = count < 35 ? .day : count < 210 ? .weekOfYear : .month
        let from = cal.dateInterval(of: unit, for: first)?.start ?? first
        let until = cal.dateInterval(of: unit, for: now)?.end ?? now
        let groups = Dictionary(grouping: shots.compactMap(\.date)) { cal.dateInterval(of: unit, for: $0)?.start ?? $0 }
        let latest = groups.keys.max()
        let drinks = Dictionary(grouping: shots, by: \.drink)
        HStack(spacing: 12) {
            BrewNumber(label: L("Cafés", "Coffees"), value: String(shots.count))
            BrewNumber(label: L("Avec lait", "Milk"), value: String(shots.filter(\.isMilkDrink).count))
            BrewNumber(label: L("Grains", "Beans"), value: fr(shots.reduce(0) { $0 + ($1.d ?? 18) }, 0), unit: "g")
        }
        Caps(unit == .day ? L("Par jour", "Daily") : unit == .month ? L("Par mois", "Monthly") : L("Par semaine", "Weekly"))
        Chart(groups.keys.sorted(), id: \.self) { date in
            BarMark(x: .value(L("Date", "Date"), date, unit: unit),
                    y: .value(L("Cafés", "Coffees"), groups[date]?.count ?? 0))
                .foregroundStyle(date == latest ? Color.accent : Color.ink)
        }
        .chartYScale(domain: 0...max(groups.values.map(\.count).max() ?? 1, 2))
        .chartXScale(domain: from...until)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .frame(height: 135)
        ForEach(drinks.keys.sorted(), id: \.self) { drink in
            let number = drinks[drink]?.count ?? 0
            HStack {
                Text(drink).font(.bodyText(15))
                Spacer()
                Text("\(number)  ·  \(fr(100 * Double(number) / Double(shots.count), 0)) %").font(.mono(13))
            }
        }
    }
}

private struct StatsQuality: View {
    let shots: [Shot]
    @Binding var chosen: Int?

    var body: some View {
        let bags = Dictionary(grouping: shots.filter { $0.c != nil }) { $0.c ?? 0 }
        let ids = bags.keys.sorted()
        let current = chosen.flatMap { bags[$0] == nil ? nil : $0 } ?? shots.compactMap(\.c).first
        let selected = current.flatMap { bags[$0] } ?? shots
        let measured = selected.filter { $0.manual != true && $0.partial != true && $0.y != nil && $0.s != nil }
        let verdicts = measured.compactMap(\.v)
        let times = measured.compactMap(\.s)
        let mean = times.reduce(0, +) / Double(max(1, times.count))
        let sigma = sqrt(times.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(1, times.count)))

        StatsHeading(L("Régularité", "Consistency"))
        if !ids.isEmpty {
            Menu {
                ForEach(ids, id: \.self) { id in
                    Button((bags[id]?.first?.n ?? "—") + " · #\(id)") { chosen = id }
                }
            } label: {
                Label(selected.first?.n ?? L("Sachet", "Bag"), systemImage: "chevron.down")
                    .font(.title(18)).frame(minHeight: 44)
            }
        }
        if times.isEmpty {
            Text(L("Aucune pesée complète.", "No complete measurements."))
        } else {
            if !verdicts.isEmpty {
                LabeledContent(L("Dans la cible", "On target"), value: "\(verdicts.filter { $0 == 0 }.count) / \(verdicts.count)")
            }
            LabeledContent(L("Temps moyen", "Mean time"), value: fr(mean) + " s")
            if times.count > 1 {
                LabeledContent(L("Écart type", "Standard deviation"), value: fr(sigma) + " s")
            }
            Text(L("Pesées complètes du sachet, toutes recettes confondues.", "Complete measurements for this bag, across recipes."))
                .font(.footnote).foregroundStyle(Color.mute)
        }
        let grinds = selected.filter { $0.g != nil && $0.date != nil }.sorted { $0.t < $1.t }
        if !grinds.isEmpty {
            Caps(L("Mouture", "Grind") + " · " + Grinder.current.name)
            Chart(grinds) { shot in
                if let date = shot.date, let grind = shot.g {
                    LineMark(x: .value("Date", date), y: .value("Grind", grind)).foregroundStyle(Color.ink).interpolationMethod(.stepEnd)
                    PointMark(x: .value("Date", date), y: .value("Grind", grind)).foregroundStyle(Color.accent)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 130)
        }
    }
}

private struct StatsRanking: View {
    @Environment(Hub.self) private var hub
    let shots: [Shot]
    private struct Result: Identifiable {
        let id: Int
        let name: String
        let count: Int
        let average: Double
    }

    private var ranked: [Result] {
        let grouped = Dictionary(grouping: shots.filter { $0.c != nil }) { $0.c ?? 0 }
        return grouped.compactMap { id, rows -> Result? in
            let ratings = rows.map { hub.rating($0) }.filter { $0 > 0 }
            guard !ratings.isEmpty else { return nil }
            return Result(id: id, name: rows.first?.n ?? "—", count: ratings.count,
                          average: Double(ratings.reduce(0,+)) / Double(ratings.count))
        }.sorted { $0.average == $1.average ? $0.count > $1.count : $0.average > $1.average }
    }

    var body: some View {
        let results = ranked
        StatsHeading(L("Tes cafés préférés", "Top coffees"))
        if results.isEmpty {
            Text(L("Note tes cafés dans l’historique pour les comparer.", "Rate your coffees in History to compare them."))
        }
        ForEach(results) { result in
            HStack {
                VStack(alignment: .leading) {
                    Text(result.name).font(.title(17))
                    Text(L("Notes", "Ratings") + " · \(result.count)").font(.mono())
                }
                Spacer()
                Label(fr(result.average) + " / 5", systemImage: "star.fill").font(.mono(14, bold: true))
            }
        }
    }
}

private struct StatsCosts: View {
    @Environment(Hub.self) private var hub
    let shots: [Shot]
    let now: Date

    var body: some View {
        StatsHeading(L("Coût des grains", "Bean cost"))
        row(L("Période", "Selected period"), shots)
        row(L("Ce mois", "This month"), current(.month))
        row(L("Cette année", "This year"), current(.year))
        Text(L("Total des doses dont le prix est connu. Les chiffres indiquent la couverture des prix.",
               "Only priced doses count. Fractions show how many coffees have prices.")).font(.footnote).foregroundStyle(Color.mute)
    }

    private func current(_ unit: Calendar.Component) -> [Shot] {
        hub.shots.filter { $0.date.map { $0 <= now && Calendar.current.isDate($0, equalTo: now, toGranularity: unit) } ?? false }
    }

    private func row(_ title: String, _ records: [Shot]) -> some View {
        let values = records.compactMap { hub.beanCost($0) }
        return LabeledContent(title) {
            Text("\(values.count)/\(records.count)").font(.mono())
            Text(values.isEmpty ? "—" : money(values.reduce(0,+))).font(.title(17))
        }
    }
}
