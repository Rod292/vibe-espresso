import SwiftUI

struct StatsStock: View {
    @Environment(Hub.self) private var hub
    let now: Date

    private func priority(_ coffee: Coffee) -> Int {
        guard !coffee.finished else { return 10000 }
        guard let days = coffee.roast_days, days >= 0 else { return 1000 }
        let (start, end) = coffee.windowDays
        return days < start ? 2000 + start - days : end - days
    }

    var body: some View {
        let bags = (hub.state?.cafes ?? []).sorted { priority($0) < priority($1) }
        let cups = bags.reduce(0) { $0 + $1.cupsLeft }
        let start = StatsPeriod.week.start(on: now)
        let recent = hub.shots.filter { $0.date.map { $0 >= start && $0 <= now } ?? false }
        let used = recent.count
        VStack(alignment: .leading, spacing: 14) {
            if bags.isEmpty {
                ContentUnavailableView(L("Aucun sachet en service", "No active bags"), systemImage: "bag")
            } else {
                HStack {
                    BrewNumber(label: L("Doses", "Doses"), value: String(cups))
                    BrewNumber(label: L("Autonomie", "Supply"), value: used > 0 ? fr(Double(7 * cups) / Double(used), 0) : "—",
                               unit: L("j", "days"))
                }.padding(16).foregroundStyle(Color.paper).background(Color.ink)
                Text(L("Estimation selon les \(used) cafés des 7 derniers jours.", "Estimate based on \(used) coffees over the last 7 days."))
                    .font(.footnote).foregroundStyle(Color.mute)
                StatsHeading(L("Ordre de dégustation", "What to brew first"))
                Text(L("Les sachets proches de la fin de leur fenêtre passent en premier. Les dates restent indicatives.",
                       "Bags nearing the end of their tasting window come first. Dates are estimates.")).font(.bodyText(15))
                ForEach(bags) { bag in
                    HStack {
                        Text(bag.name).font(.title(21))
                        Spacer()
                        if bag.isLow { Pill(text: bag.finished ? L("Terminé", "Finished") : L("À racheter", "Low")) }
                    }
                    if let window = bag.windowLabel { Text(window) }
                    HStack {
                        StockBar(fill: bag.fill, color: bag.isLow ? .accent : .ink)
                        Text(fr(bag.stock ?? 0, 0) + " g · \(bag.cupsLeft) doses").font(.mono(13))
                    }
                    let grams = recent.filter { $0.c == bag.id }.reduce(0.0) { $0 + ($1.d ?? bag.doseOrDefault) }
                    if grams > 0, !bag.finished {
                        let days = Int(7 * (bag.stock ?? 0) / grams)
                        if let end = Calendar.current.date(byAdding: .day, value: days, to: now) {
                            Text(L("Fin estimée · ", "Estimated finish · ") + end.formatted(.dateTime.day().month(.wide).year().locale(Lang.locale))).font(.mono())
                        }
                    }
                    Divider()
                }
                if let favorite = hub.buyAgain {
                    Label(L("Bien noté, à racheter · ", "Top rated, buy again · ") + favorite.name, systemImage: "star.fill")
                }
            }
        }
    }
}
