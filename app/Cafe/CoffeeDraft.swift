import Foundation

/// A draft keeps the original bag so that editing never overwrites the stock.
struct CoffeeDraft: Identifiable {
    let id = UUID()
    let original: Coffee?
    var coffee: Coffee
    var scan = false
    var imported = false
    var followEstimate: Bool
    var hasRoast = false
    var roast = Date()

    static let levels = ["light", "medium-light", "medium", "medium-dark", "dark"]
    static let methods = ["Espresso", "Americano", "Latte", "Cappuccino", "Filter", "French Press"]
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    init(_ existing: Coffee? = nil, scan: Bool = false) {
        original = existing
        coffee = existing ?? Coffee(id: 0, name: "")
        self.scan = scan
        followEstimate = existing == nil
        if let value = coffee.roast, let date = Self.dateFormatter.date(from: value) {
            hasRoast = true
            roast = date
        }
        if existing == nil {
            coffee.bag = 250
            coffee.stock = 250
            coffee.dose = 18
            coffee.grind = 15
        }
    }

    var preview: Coffee {
        var candidate = coffee
        // Unfinished input can exceed the integer range in windowDays.
        if let n = candidate.rest_min, !(1...365).contains(n) { candidate.rest_min = nil }
        if let n = candidate.rest_max, !(1...365).contains(n) { candidate.rest_max = nil }
        candidate.roast = hasRoast ? Self.dateFormatter.string(from: roast) : nil
        candidate.roast_days = hasRoast ? Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: roast),
                                                                         to: Calendar.current.startOfDay(for: .now)).day : nil
        return candidate
    }

    func duplicate(in bags: [Coffee]) -> Coffee? {
        func normalized(_ raw: String) -> String {
            raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        }
        let name = normalized(coffee.name)
        return bags.first { other in
            other.id != original?.id && other.archived != true && (other.stock ?? 0) > 0 &&
            abs((other.bag ?? 250) - (coffee.bag ?? 250)) < 0.01 && normalized(other.name) == name
        }
    }

    private static let strings: [(String, WritableKeyPath<Coffee, String?>, Int)] = [
        ("roaster", \.roaster, 96), ("origin", \.origin, 96), ("region", \.region, 96), ("variety", \.variety, 96),
        ("process", \.process, 96), ("altitude", \.altitude, 64), ("bean_size", \.bean_size, 64),
        ("aromas", \.aromas, 180), ("roast_level", \.roast_level, 24), ("methods", \.methods, 100),
        ("notes", \.notes, 360), ("source", \.source, 384)
    ]
    private static let numbers: [(String, WritableKeyPath<Coffee, Double?>, ClosedRange<Double>)] = [
        ("bag", \.bag, 1...5000), ("price", \.price, 0.01...10000),
        ("dose", \.dose, 5...30), ("target_y", \.target_y, 5...150), ("target_s", \.target_s, 12...90),
        ("filter_g", \.filter_g, 0.1...500), ("filter_ml", \.filter_ml, 0.1...5000), ("filter_s", \.filter_s, 1...3600),
        ("rest_min", \.rest_min, 1...365), ("rest_max", \.rest_max, 1...365),
        ("acidity", \.acidity, 1...5), ("body", \.body, 1...5), ("sweetness", \.sweetness, 1...5)
    ]

    var issue: String? {
        if coffee.name.utf8.count > 96 { return L("Raccourcis le nom du café.", "Shorten the coffee name.") }
        guard let bag = coffee.bag, (1...5000).contains(bag) else { return L("Indique un poids entre 1 et 5 000 g.", "Enter a bag size between 1 and 5,000 g.") }
        guard let stock = coffee.stock, (0...bag).contains(stock) else { return L("Le reste doit être compris entre 0 et le poids du sachet.", "Check that the remaining weight fits the bag.") }
        if let a = coffee.rest_min, let b = coffee.rest_max, a > b {
            return L("La dégustation doit commencer avant la fin de la fenêtre.", "The tasting window must start before it ends.")
        }
        for (field, path, limit) in Self.strings where (coffee[keyPath: path]?.utf8.count ?? 0) > limit {
            return L("Texte trop long", "Text too long") + " · " + Self.label(field)
        }
        for duration in [coffee.rest_min, coffee.rest_max].compactMap({ $0 }) where duration.rounded() != duration {
            return L("Saisis un nombre entier de jours.", "Enter whole days.")
        }
        for (field, path, range) in Self.numbers {
            if let value = coffee[keyPath: path], !range.contains(value) {
                return Self.label(field) + " · " + L("valeur hors limites", "value out of range") + " (\(range.lowerBound)–\(range.upperBound))"
            }
        }
        return nil
    }

    private static func label(_ field: String) -> String {
        let names = ["target_y": L("En tasse", "Yield"), "target_s": L("Durée", "Time"), "roaster": L("Torréfacteur", "Roaster"), "origin": L("Pays", "Country"), "region": L("Région", "Region"),
                     "variety": L("Variété", "Variety"), "process": L("Procédé", "Process"), "bean_size": L("Calibre", "Bean size"),
                     "aromas": L("Arômes", "Aromas"), "source": "URL", "price": L("Prix", "Price"),
                     "rest_min": L("Premier jour", "First day"), "rest_max": L("Dernier jour", "Last day"),
                     "filter_g": L("Filtre · café", "Filter · coffee"), "filter_ml": L("Filtre · eau", "Filter · water"),
                     "filter_s": L("Filtre · durée", "Filter · time")]
        return names[field] ?? field.capitalized
    }

    func fields(estimate: Double) -> [String: Any] {
        let value = preview
        var output: [String: Any] = ["name": value.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                     "roast": value.roast ?? "", "stock": value.stock ?? 0,
                                     "grind": followEstimate ? estimate : value.grind ?? Grinder.current.start,
                                     "estimated": followEstimate || (original?.estimated == true && original?.grind == value.grind)]
        if let original { output["id"] = original.id }
        for (name, path, _) in Self.strings where value[keyPath: path] != nil || original?[keyPath: path] != nil {
            output[name] = (value[keyPath: path] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (name, path, _) in Self.numbers where value[keyPath: path] != nil || original?[keyPath: path] != nil {
            output[name] = value[keyPath: path] ?? 0.0
        }
        return output
    }

    /// A label can neither change an existing stock nor create a bag by itself.
    static func imported(_ data: [String: String]) -> CoffeeDraft? {
        var result = CoffeeDraft()
        var found = false
        if let name = data["name"], !name.isEmpty { result.coffee.name = name; found = true }
        for (key, path, _) in strings {
            guard var value = data[key], !value.isEmpty else { continue }
            if key == "roast_level" && !levels.contains(value) { continue }
            if key == "methods" {
                let listed = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                value = methods.filter { listed.contains($0.lowercased()) }.joined(separator: ", ")
                if value.isEmpty { continue }
            }
            result.coffee[keyPath: path] = value
            if key != "source" { found = true }
        }
        for (key, path, range) in numbers {
            guard let raw = data[key], let value = Double(raw.replacingOccurrences(of: ",", with: ".")), range.contains(value) else { continue }
            if ["sweetness", "acidity", "body", "rest_min", "rest_max"].contains(key), value != value.rounded() { continue }
            result.coffee[keyPath: path] = value
            if key == "bag" { result.coffee.stock = value }
            found = true
        }
        if let raw = data["roast"], let date = dateFormatter.date(from: raw), date <= Date(), dateFormatter.string(from: date) == raw {
            result.roast = date
            result.hasRoast = true
            found = true
        }
        result.imported = true
        return found ? result : nil
    }
}
