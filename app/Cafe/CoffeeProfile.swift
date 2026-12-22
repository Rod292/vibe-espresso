import Foundation

private func folded(_ s: String?) -> String {
    (s ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

private func entries(_ raw: String?) -> [String] {
    var seen = Set<String>()
    return (raw ?? "").components(separatedBy: CharacterSet(charactersIn: ",;·\n"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert(folded($0)).inserted }
}

enum Taste: String, Codable, CaseIterable {
    case sour, bitter, thin, strong, balanced, excellent
    var title: String {
        switch self {
        case .sour: L("Trop acide", "Too sour")
        case .bitter: L("Trop amer", "Too bitter")
        case .thin: L("Trop léger", "Too light")
        case .strong: L("Trop intense", "Too strong")
        case .balanced: L("Équilibré", "Balanced")
        case .excellent: L("Excellent", "Excellent")
        }
    }
}

struct Tasting: Codable, Equatable {
    var taste: Taste?
    var notes = ""
    var summary: String { [taste?.title, notes].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
}

struct GrindEstimate {
    let value: Double
    let reason: String
    let confidence: String
}

extension Coffee {
    var aromaList: [String] { entries(aromas) }
    var recommendedMethods: [String] {
        let stated = entries(methods)
        if !stated.isEmpty { return stated }
        let text = folded(aromas)
        let rich = ["chocol", "cacao", "noisett", "caramel", "nut", "pralin"].contains { text.contains($0) }
        let bright = ["fruit", "flor", "agrum", "citr", "jasmin", "peach", "mang"].contains { text.contains($0) }
        if (rich || roast_level == "dark" || roast_level == "medium-dark") && !bright {
            return ["Latte", "Espresso", "Cappuccino"]
        }
        if bright || roast_level == "light" || roast_level == "medium-light" { return ["Filter", "Americano", "Espresso"] }
        return ["Espresso", "Americano"]
    }
    var windowDays: (Int, Int) {
        let light = roast_level?.contains("light") == true
        let dark = roast_level?.contains("dark") == true
        let start = Int(rest_min ?? (light ? 10 : dark ? 3 : 7))
        let end = Int(rest_max ?? (light ? 42 : dark ? 21 : 30))
        return (start, max(start, end))
    }
    var windowLabel: String? {
        guard let days = roast_days, days >= 0 else { return nil }
        let (start, end) = windowDays
        if days < start { return L("Repos conseillé · encore \(start - days) j", "Rest for ≈ \(start - days) more days") }
        if days > end { return L("À goûter en priorité · J+\(days)", "Brew soon · day \(days)") }
        return L("À déguster · J+\(days)", "Ready to taste · day \(days)")
    }
    var doseCost: Double? {
        guard let price, price > 0, let bag, bag > 0 else { return nil }
        return price * doseOrDefault / bag
    }
    func similarity(to other: Coffee) -> Int {
        var score = 0
        if let level = roast_level, level == other.roast_level { score += 4 }
        for (a,b) in [(process, other.process), (variety, other.variety), (origin, other.origin), (bean_size, other.bean_size)] {
            if !folded(a).isEmpty && folded(a) == folded(b) { score += 1 }
        }
        return score + min(3, Set(aromaList.map(folded)).intersection(other.aromaList.map(folded)).count)
    }
}

extension Hub {
    var allBags: [Coffee] { (state?.cafes ?? []) + (state?.archived ?? []) }

    func estimate(for coffee: Coffee) -> GrindEstimate {
        let grinder = Grinder.current
        let low = L("Faible", "Low")
        let medium = L("Moyenne", "Medium")
        var candidates: [(coffee: Coffee, value: Double, score: Int)] = []
        for bag in allBags {
            let values = shots.compactMap { shot -> Double? in
                guard shot.c == bag.id, shot.partial != true, shot.manual != true,
                      let dose = shot.d, abs(coffee.doseOrDefault - dose) <= 0.5,
                      let grams = shot.y, abs(grams - coffee.targetYield) <= coffee.targetYield * 0.1,
                      let time = shot.s, time >= (coffee.target_s ?? 25) - 2, time <= (coffee.target_s ?? 30) + 2,
                      let grind = shot.g, (Grinder.current.min...Grinder.current.max).contains(grind),
                      rating(shot) == 0 || rating(shot) >= 3 else { return nil }
                return grind
            }
            guard let recent = values.first else { continue }
            if !folded(coffee.name).isEmpty && folded(bag.name) == folded(coffee.name) &&
                (folded(bag.roaster) == folded(coffee.roaster) || folded(coffee.roaster).isEmpty) {
                return GrindEstimate(value: recent, reason: L("Dernier essai réussi avec ce café.", "Last successful shot with this coffee."),
                                     confidence: values.filter { abs($0 - recent) <= grinder.nudge }.count >= 2 ? L("Élevée", "High") : medium)
            }
            candidates.append((bag, recent, coffee.similarity(to: bag)))
        }
        let similar = candidates.filter { $0.score >= 4 }
        let values = (similar.count >= 2 ? similar : candidates).map(\.value).sorted()
        let n = values.count
        let median = n < 2 ? grinder.start : (values[(n-1)/2] + values[n/2]) / 2
        let adjust: Double
        if similar.count >= 2 { adjust = 0 }
        else if coffee.roast_level?.contains("light") == true { adjust = grinder.toward(-1) }
        else if coffee.roast_level?.contains("dark") == true { adjust = grinder.toward(1) }
        else { adjust = 0 }
        let reason: String
        if similar.count >= 2 { reason = L("Médiane de \(n) cafés proches.", "Median of \(n) similar coffees.") }
        else if n >= 2 { reason = L("Base de \(n) cafés sur ton moulin.", "Based on \(n) coffees on your grinder.") }
        else { reason = L("Point de départ sans assez de mesures.", "Starting point with limited data.") }
        let detail = adjust == 0 ? "" : L(" Torréfaction ", " Roast ") + (adjust > 0 ? "+" : "−") + marks(abs(adjust))
        return GrindEstimate(value: grinder.snap(median + adjust),
                             reason: reason + detail, confidence: similar.count >= 2 ? medium : low)
    }

    func score(_ bag: Coffee, method: String? = nil) -> Double? {
        let scores = shots.compactMap { shot -> Double? in
            guard shot.c == bag.id, method == nil || method == shot.drink else { return nil }
            let stars = rating(shot)
            if stars > 0 { return Double(stars) }
            switch tastings[String(shot.t)]?.taste {
            case .excellent: return 5
            case .balanced: return 4
            case nil: return nil
            default: return 2
            }
        }
        return scores.isEmpty ? nil : scores.reduce(0,+) / Double(scores.count)
    }

    var preferredAromas: [String] {
        var counts: [String: Int] = [:]
        for c in allBags where (score(c) ?? 0) >= 4 {
            for aroma in c.aromaList { counts[aroma.lowercased(), default: 0] += 1 }
        }
        return counts.keys.sorted { a,b in
            let x = counts[a] ?? 0, y = counts[b] ?? 0
            return x == y ? a < b : x > y
        }.prefix(3).map { $0 }
    }

    var buyAgain: Coffee? {
        allBags.filter { ($0.archived == true || $0.isLow) && (score($0) ?? 0) >= 4 }
            .max { (score($0) ?? 0) < (score($1) ?? 0) }
    }

    func recommendedBag(for method: String) -> Coffee? {
        let available = (state?.cafes ?? []).filter { !$0.finished }
        let favorites = allBags.filter { (score($0) ?? 0) >= 4 }
        func relevance(_ c: Coffee) -> Double {
            let fit = c.recommendedMethods.contains(method) ? 2.0 : 0
            let affinity = favorites.map { c.similarity(to: $0) }.max() ?? 0
            return fit + (score(c, method: method) ?? score(c) ?? 3) - 3 + Double(affinity) / 10
        }
        return available.filter { relevance($0) > 0 }.max { relevance($0) < relevance($1) }
    }
}

extension Hub {
    func beanCost(_ shot: Shot) -> Double? {
        if let cost = shot.cost { return cost }
        guard let c = allBags.first(where: { $0.id == shot.c }), let price = c.price,
              let grams = c.bag, grams > 0, let dose = shot.d else { return nil }
        return price * dose / grams
    }
}
