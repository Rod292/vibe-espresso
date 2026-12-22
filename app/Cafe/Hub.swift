import Foundation
import Observation

// What the hub returns (firmware/hub): /api/state and /api/shots.

struct Coffee: Codable, Identifiable, Equatable {
    var id: Int
    var name: String
    var creation_id: String?
    var origin: String?
    var roast: String?
    var bag: Double?
    var stock: Double?
    var grind: Double?
    var dose: Double?
    var target_y: Double?
    var target_s: Double?
    var targetYield: Double { target_y ?? (doseOrDefault * 2) }
    var roaster: String?
    var region: String?
    var variety: String?
    var process: String?
    var altitude: String?
    var roast_level: String?
    var aromas: String?
    var methods: String?
    var bean_size: String?
    var source: String?
    var notes: String?
    var acidity: Double?
    var body: Double?
    var sweetness: Double?
    var price: Double?
    var rest_min: Double?
    var rest_max: Double?
    var filter_g: Double?
    var filter_ml: Double?
    var filter_s: Double?
    var good_g: Double?
    var good_d: Double?
    var estimated: Bool?
    var sensitivity: Double?
    var sensitivity_n: Int?
    var roast_days: Int?
    var good_s: Double?
    var good_y: Double?
    var good_days: Int?
    var archived: Bool?   // finished bag: kept with its settings, out of the lists

    /// Not enough left for one coffee.
    var finished: Bool { (stock ?? 0) < doseOrDefault }
    var doseOrDefault: Double { dose ?? 18 }
    var cupsLeft: Int { Int((stock ?? 0) / max(doseOrDefault, 1)) }
    var fill: Double { min(1, (stock ?? 0) / max(bag ?? 250, 1)) }
    var isLow: Bool { (stock ?? 0) < 3 * doseOrDefault }
    var subtitle: String {
        var parts: [String] = []
        if let roaster, !roaster.isEmpty { parts.append(roaster) }
        if let origin, !origin.isEmpty { parts.append(origin) }
        if let d = roast_days, d >= 0 { parts.append(L("torréfié il y a \(d) j", "roasted \(d) d ago")) }
        return parts.joined(separator: " · ")
    }
}

/// The grinder described in the hub's config.h. Advice and settings are shown in its own marks.
struct Grinder: Codable, Equatable {
    var name = "Grinder"
    var min = 0.0, max = 30.0, step = 0.5, nudge = 0.5, start = 15.0
    var decimals = 1
    var lower_is_finer = true

    static var current = Grinder()

    /// Change in marks for a coarser (+1) or finer (-1) grind.
    func toward(_ verdict: Int) -> Double { Double(verdict) * (lower_is_finer ? nudge : -nudge) }
    func clamp(_ value: Double) -> Double { Swift.min(max, Swift.max(min, value)) }
    func snap(_ value: Double) -> Double { clamp(min + ((value - min) / step).rounded() * step) }
}

/// A grinder setting, with the precision of the grinder's own marks.
func marks(_ value: Double) -> String { fr(value, Grinder.current.decimals) }

/// An amount in the currency set in the hub's config.h.
func money(_ value: Double) -> String { fr(value, 2) + " " + (Lang.currency) }

struct Shot: Codable, Identifiable, Equatable {
    var t: Int
    var k: String?      // "milk": a line that marks shot `ref` as a milk drink
    var ref: Int?
    var c: Int?
    var n: String?
    var g: Double?
    var d: Double?
    var s: Double?
    var y: Double?
    var inferred: Bool?
    var manual: Bool?
    var cost: Double?
    var debit: Double?
    var learned: Bool?
    var partial: Bool?
    var why: String?
    var target_y: Double?
    var target_s: Double?
    var fm: Double?
    var v: Int?
    var ng: Double?
    var w: [Int]?
    var milk: Bool?
    var b: String?      // drink selected when the shot was pulled

    var id: Int { t }
    static let drinks = ["Espresso", "Latte", "Cappuccino", "Americano"]
    var drink: String { b ?? (milk == true ? "Latte" : "Espresso") }
    /// Steam alone may belong to another drink made right after.
    var isMilkDrink: Bool {
        guard let b, !b.isEmpty else { return milk == true }
        return b == "Latte" || b == "Cappuccino"
    }

    var date: Date? { t > 1_000_000_000 ? Date(timeIntervalSince1970: TimeInterval(t)) : nil }
    var verdict: Int { v ?? 0 }
    /// Change to make on the grinder, signed: "-3", "+1". Empty when the shot is on target.
    var step: String {
        guard verdict != 0 else { return "" }
        var delta = Grinder.current.toward(verdict)
        if let g, let ng, (ng - g) * delta > 0 { delta = ng - g }
        return (delta > 0 ? "+" : "") + String(format: "%.\(delta == delta.rounded() ? 0 : Grinder.current.decimals)f", delta)
    }
    var verdictText: String { partial == true ? L("À vérifier", "Check yield") : verdict > 0 ? L("trop lent", "too slow") : verdict < 0 ? L("trop rapide", "too fast") : L("dans la cible", "on target") }
    var advice: String { partial == true ? L("À vérifier", "Check yield") : verdict > 0 ? L("Trop lent : mouds plus gros", "Too slow: grind coarser") : verdict < 0 ? L("Trop rapide : mouds plus fin", "Too fast: grind finer") : L("Dans la cible : garde ce réglage", "On target: keep this setting") }
    var summary: String {
        var parts: [String] = []
        if let y { parts.append("\(fr(y)) g \(L("en", "in")) \(fr(s ?? 0)) s") } else { parts.append("\(fr(s ?? 0)) s") }
        if let g { parts.append("\(L("mouture", "grind")) \(marks(g))") }
        return parts.joined(separator: " · ")
    }
}

struct HubState: Codable {
    var v: Int?   // the hub's change counter
    struct Sensors: Codable { var imu: Bool; var scale: Bool; var plug: Bool; var has_plug: Bool? }
    struct Live: Codable { var stop_g: Double?; var dripping: Bool?; var steam_s: Int?; var vib_mg: Double?; var weight_g: Double?; var flow_gs: Double?; var power_w: Double?; var shot_s: Double?; var yield_g: Double? }
    var milk_candidates: [Int]?
    var storage_error: Bool?
    var mode: String
    var machine: String
    var on_since: String?
    var date: String?
    var drink: String?
    var lang: String?   // screen language: "fr" or "en"
    var today: Int
    var sensors: Sensors
    var live: Live
    var coffee: Coffee?
    var cafes: [Coffee]          // bags in use
    var archived: [Coffee]?      // finished bags
    var last: Shot?
    var grinder: Grinder?
    var machine_name: String?
    var machine_details: String?
    var currency: String?

    /// Update the list and the selection before publishing the new observable state.
    @discardableResult
    mutating func archiveBag(_ id: Int) -> Bool {
        guard let i = cafes.firstIndex(where: { $0.id == id }) else { return false }
        var bag = cafes.remove(at: i)
        bag.archived = true
        archived = [bag] + (archived ?? [])
        if coffee?.id == id { coffee = cafes.first }
        return true
    }

    var machineLabel: String {
        switch machine {
        case "ready": sensors.has_plug == false ? L("EN SERVICE", "IN USE") : L("PRÊTE", "READY")
        case "heating": L("CHAUFFE", "HEATING")
        case "off": L("ÉTEINTE", "OFF")
        default: L("PRISE ABSENTE", "NO PLUG")
        }
    }
}

func fr(_ value: Double, _ decimals: Int = 1) -> String {
    let text = String(format: "%.\(decimals)f", value)
    return Lang.en ? text : text.replacingOccurrences(of: ".", with: ",")
}

@MainActor @Observable
final class Hub {
    var state: HubState? {
        didSet { adoptSettings(); if let next = state?.lang, next != lang { lang = next } }  // the hub decides the language
    }
    /// Follow the grinder and the currency set on the hub.
    private func adoptSettings() {
        if let grinder = state?.grinder, grinder.step > 0, grinder.max > grinder.min { Grinder.current = grinder }
        if let currency = state?.currency, !currency.isEmpty { Lang.currency = currency }
    }

    var machineName: String { state?.machine_name ?? L("Machine à espresso", "Espresso machine") }

    /// Language of the screens and the app: "fr" or "en". Changing it rebuilds the whole interface (see CafeApp).
    var lang: String = Lang.en ? "en" : "fr" {
        didSet {
            Lang.en = lang == "en"
            UserDefaults.standard.set(lang, forKey: "lang")
        }
    }
    var shots: [Shot] = []          // most recent first, lattes marked
    private var sendError: String?
    var syncError: String? {
        state?.storage_error == true ? L("Stockage du Dial à vérifier.", "Check Dial storage.") : sendError
    }
    var unconfirmed: [Shot] = []
    var tastings: [String: Tasting] = UserDefaults.standard.data(forKey: "tastings")
        .flatMap { try? JSONDecoder().decode([String: Tasting].self, from: $0) } ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(tastings), forKey: "tastings") }
    }
    var ratings = UserDefaults.standard.dictionary(forKey: "ratings") as? [String: Int] ?? [:]

    func rating(_ shot: Shot) -> Int { ratings[String(shot.t)] ?? 0 }

    func rate(_ shot: Shot, stars: Int) {
        ratings[String(shot.t)] = min(5, max(0, stars))
        UserDefaults.standard.set(ratings, forKey: "ratings")
    }

    func favorite(for coffee: Coffee) -> Shot? {
        shots.filter { $0.c == coffee.id && $0.d == coffee.doseOrDefault && $0.y != nil && rating($0) >= 4 }
            .max { rating($0) < rating($1) }
    }

    var reachable = true
    var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "hubHost") }
    }

    private var historyDue = Date.distantPast
    private var polling: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        return URLSession(configuration: config)
    }()

    // Last copy received from the hub, kept on the phone: history and bags stay readable when it is unplugged.
    private static let cacheFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private static let stateFile = cacheFolder.appendingPathComponent("state.json")
    private static let shotsFile = cacheFolder.appendingPathComponent("shots.json")
    private static let pendingFile = cacheFolder.appendingPathComponent("pending.json")
    private var savedStateV: Int?

    init() {
        host = UserDefaults.standard.string(forKey: "hubHost") ?? "espresso-hub.local"
        try? FileManager.default.createDirectory(at: Self.cacheFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.shotsFile), let saved = try? JSONDecoder().decode([Shot].self, from: data) { shots = saved }
        if let data = try? Data(contentsOf: Self.pendingFile), let saved = try? JSONDecoder().decode([PendingAction].self, from: data) { pending = saved }
        if let data = try? Data(contentsOf: Self.stateFile), let saved = try? JSONDecoder().decode(HubState.self, from: data) { state = saved }
        adoptSettings()
        for i in pending.indices where pending[i].token == nil { pending[i].token = UUID() }
        for i in failedActions.indices where failedActions[i].token == nil { failedActions[i].token = UUID() }
    }

    private func url(_ path: String) -> URL? { URL(string: "http://\(host)\(path)") }

    func start() {
        polling?.cancel()
        polling = Task {
            while !Task.isCancelled {
                await refreshState()
                if reachable && historyDue <= .now && state?.mode != "running" {
                    await refreshShots()
                }
                try? await Task.sleep(for: .milliseconds(state?.mode == "running" ? 350 : 2000))
            }
        }
    }

    func stop() { polling?.cancel() }

    func refreshState() async {
        guard let url = url("/api/state") else { return }
        if !pending.isEmpty && !flushing && (pending.first?.retryAt ?? .distantPast) <= .now {
            Task { await flush() }
        }
        do {
            let generation = mutation
            let (data, _) = try await session.data(from: url)
            guard !Task.isCancelled, generation == mutation else { return }
            var next = try JSONDecoder().decode(HubState.self, from: data)
            if state?.mode == "running" && next.mode != "running" {
                // The last drops are still measured for a few seconds.
                historyDue = .now.addingTimeInterval(4)
            }
            let shotChanged = next.last?.t != state?.last?.t || next.last?.milk != state?.last?.milk || next.last?.b != state?.last?.b
            rawState = data
            if !pending.isEmpty, let local = state {
                // Live values and sensors keep following the hub while retries are pending.
                next.cafes = local.cafes
                next.archived = local.archived
                next.coffee = local.coffee
                next.drink = local.drink
                next.lang = local.lang
                if pending.contains(where: { $0.path.hasPrefix("/api/shots/") }) {
                    next.last = local.last
                    next.today = local.today
                }
                state = next
                reachable = true
                return
            }
            if pending.isEmpty { sendError = nil }
            state = next
            reachable = true
            if next.v == nil || next.v != savedStateV {  // only rewrite the copy when something changed
                try? data.write(to: Self.stateFile, options: .atomic)
                savedStateV = next.v
            }
            if shotChanged { await refreshShots() }
        } catch {
            if Task.isCancelled { return }
            reachable = false
        }
    }

    var rawJournal: Data?
    var rawState: Data?

    func refreshShots() async {
        let generation = mutation
        guard pending.isEmpty, let url = url("/api/shots?all=1"),
              let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 30)),
              (response as? HTTPURLResponse)?.statusCode == 200, generation == mutation, pending.isEmpty,
              let lines = try? JSONDecoder().decode([Shot].self, from: data) else { return }
        rawJournal = data
        historyDue = .now.addingTimeInterval(60)
        unconfirmed = lines.filter { $0.k == "skip" && $0.c != nil && ($0.s ?? 0) >= 12 }.reversed()
        let milk = Set(lines.filter { $0.k == "milk" }.compactMap(\.ref))
        shots = lines.filter { $0.k == nil }.reversed().map { shot in
            var s = shot
            s.milk = shot.milk == true || milk.contains(shot.t)
            if s.inferred == true && s.milk == true { s.b = "Latte" }
            return s
        }
        try? JSONEncoder().encode(shots).write(to: Self.shotsFile, options: .atomic)
    }

    // ---------- Changes made without the hub ----------
    // Each change applies in the app right away. If the hub doesn't answer, it waits in a queue
    // kept on the phone, and is sent in order as soon as the hub is back.

    /// A request waiting to be sent. `tempID`: temporary identifier of a bag created offline.
    struct PendingAction: Codable {
        var path: String
        var body: Data?
        var tempID: Int?
        var token: UUID? = UUID()
        var status: Int?
        var attempts: Int?
        var retryAt: Date?
        var submitted: Bool?
        var changes: Data?
        var deleteAfterCreate: Bool?

        var fields: [String: Any] {
            (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }
    }

    private(set) var pending: [PendingAction] = [] {
        didSet { try? JSONEncoder().encode(pending).write(to: Self.pendingFile, options: .atomic) }
    }
    private(set) var failedActions = UserDefaults.standard.data(forKey: "failedActions")
        .flatMap { try? JSONDecoder().decode([PendingAction].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(failedActions), forKey: "failedActions") }
    }
    private var flushing = false
    private var mutation = 0

    func discardFailed(_ action: PendingAction) {
        failedActions.removeAll { $0.token == action.token }
        if failedActions.isEmpty { sendError = nil }
    }

    func retryFailed(_ action: PendingAction) async {
        guard failedActions.contains(where: { $0.token == action.token }) else { return }
        var copy = action
        copy.retryAt = nil
        copy.attempts = nil
        copy.status = nil
        mutation += 1
        pending.append(copy)
        discardFailed(action)
        await flush()
    }

    private func rejectFirst(_ status: Int) {
        var action = pending[0]
        action.status = status
        failedActions.append(action)
        pending.removeFirst()
        mutation += 1
        historyDue = .distantPast
        sendError = status == 409
            ? L("Sachet déjà présent. Vérifie tes cafés avant de le rajouter.", "Bag already present. Check your coffees before adding it again.")
            : L("Modification refusée. Vérifie les actions en échec.", "Change rejected. Check failed actions.")
    }

    /// A creation already sent can't be changed. Its edits become a separate POST with the real number.
    private func acknowledge(_ next: HubState) -> Bool {
        let action = pending[0]
        if let temp = action.tempID {
            guard let key = action.fields["creation_id"] as? String,
                  let bag = (next.cafes + (next.archived ?? [])).first(where: { $0.creation_id == key }) else {
                if action.changes != nil || action.deleteAfterCreate == true { return false }
                pending.removeFirst()
                return true
            }
            if var current = state {
                if let i = current.cafes.firstIndex(where: { $0.id == temp }) { current.cafes[i].id = bag.id }
                if let i = current.archived?.firstIndex(where: { $0.id == temp }) { current.archived?[i].id = bag.id }
                if current.coffee?.id == temp { current.coffee?.id = bag.id }
                state = current
            }
            if action.deleteAfterCreate == true {
                pending[0] = PendingAction(path: "/api/cafes/delete?id=\(bag.id)")
                return true
            }
            if let changes = action.changes,
               var edit = try? JSONSerialization.jsonObject(with: changes) as? [String: Any] {
                edit["id"] = bag.id
                guard let body = try? JSONSerialization.data(withJSONObject: edit) else { return false }
                pending[0] = PendingAction(path: "/api/cafes", body: body)
                return true
            }
        }
        pending.removeFirst()
        return true
    }

    private func flush() async {
        guard !flushing, !pending.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        while let first = pending.first, !Task.isCancelled {
            guard (first.retryAt ?? .distantPast) <= .now else { return }
            guard let url = url(first.path) else {
                sendError = L("Vérifie l’adresse du Dial.", "Check the Dial address.")
                return
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("text/plain;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = first.body
            if first.tempID != nil && first.submitted != true { pending[0].submitted = true }
            guard let (data, response) = try? await session.data(for: request) else {
                if !Task.isCancelled { reachable = false }
                return
            }
            guard pending.first?.token == first.token else { continue }
            reachable = true
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if [400, 404, 409].contains(status) {
                rejectFirst(status)
                continue
            }
            guard status == 200, let next = try? JSONDecoder().decode(HubState.self, from: data), acknowledge(next) else {
                let attempts = (first.attempts ?? 0) + 1
                if attempts >= 5 { rejectFirst(status); continue }
                var retry = pending[0]
                retry.attempts = attempts
                retry.status = status
                retry.retryAt = Date.now.addingTimeInterval(pow(2.0, Double(attempts)))
                pending[0] = retry
                sendError = L("Modification en attente. Nouvel essai automatique.", "Change pending. Retrying automatically.")
                return
            }
            mutation += 1
            sendError = nil
            historyDue = .distantPast
            if pending.isEmpty { state = next; rawState = data }
            persistState()
        }
        if pending.isEmpty && state?.mode != "running" { await refreshShots() }
    }

    @discardableResult
    private func post(_ path: String, _ fields: [String: Any]? = nil, tempID: Int? = nil) async -> Bool {
        let body = fields.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        guard fields == nil || body != nil else { return false }
        let action = PendingAction(path: path, body: body, tempID: tempID)
        mutation += 1
        pending.append(action)
        persistState()
        if reachable { await flush() }
        return !failedActions.contains { $0.token == action.token }
    }

    /// Keeps the state as the app shows it, pending changes included.
    private func persistState() {
        guard let state, let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: Self.stateFile, options: .atomic)
        savedStateV = nil
    }

    /// Adds new fields to the pending creation of a temporary bag.
    private func mergeIntoCreate(_ tempID: Int, _ fields: [String: Any]) {
        guard let i = pending.firstIndex(where: { $0.tempID == tempID }) else { return }
        let sent = pending[i].submitted == true
        let previous = sent ? pending[i].changes : pending[i].body
        var body = (previous.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        for (key, value) in fields where key != "id" { body[key] = value }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        mutation += 1
        if sent { pending[i].changes = data } else { pending[i].body = data }
    }

    private static let textFields: [String: WritableKeyPath<Coffee, String?>] = [
        "roaster": \.roaster,
        "region": \.region,
        "variety": \.variety,
        "process": \.process,
        "altitude": \.altitude,
        "roast_level": \.roast_level,
        "aromas": \.aromas,
        "methods": \.methods,
        "bean_size": \.bean_size,
        "source": \.source,
        "notes": \.notes,
    ]
    private static let numericFields: [String: WritableKeyPath<Coffee, Double?>] = [
        "acidity": \.acidity,
        "body": \.body,
        "sweetness": \.sweetness,
        "price": \.price,
        "rest_min": \.rest_min,
        "rest_max": \.rest_max,
        "filter_g": \.filter_g,
        "filter_ml": \.filter_ml,
        "filter_s": \.filter_s,
    ]

    private func apply(_ fields: [String: Any], to coffee: inout Coffee) {
        for (key, path) in Self.textFields {
            if let value = fields[key] as? String { coffee[keyPath: path] = value.isEmpty ? nil : value }
        }
        for (key, path) in Self.numericFields {
            if let value = fields[key] as? Double { coffee[keyPath: path] = value > 0 ? value : nil }
        }
        if let value = fields["estimated"] as? Bool { coffee.estimated = value }
        if let v = fields["name"] as? String { coffee.name = v }
        if let v = fields["origin"] as? String { coffee.origin = v }
        if let v = fields["roast"] as? String { coffee.roast = v.isEmpty ? nil : v; coffee.roast_days = nil }
        if let v = fields["bag"] as? Double { coffee.bag = v }
        if let v = fields["stock"] as? Double { coffee.stock = v }
        if let v = fields["grind"] as? Double { coffee.grind = v }
        if let v = fields["target_y"] as? Double { coffee.target_y = v > 0 ? v : nil }
        if let v = fields["target_s"] as? Double { coffee.target_s = v > 0 ? v : nil }
        if let v = fields["dose"] as? Double { coffee.dose = v }
    }

    /// Creates or edits a bag. For an existing bag only the changed fields are sent, so the stock the hub
    /// has counted down in the meantime isn't overwritten by an old value.
    @discardableResult
    func save(_ fields: [String: Any], original: Coffee? = nil) async -> Bool {
        if let id = fields["id"] as? Int {
            guard var next = state, let i = next.cafes.firstIndex(where: { $0.id == id }) else { return false }
            let old = original ?? next.cafes[i]
            var changed: [String: Any] = ["id": id]
            for (key, before) in [("name", old.name), ("origin", old.origin ?? ""), ("roast", old.roast ?? "")] {
                if let now = fields[key] as? String, now != before { changed[key] = now }
            }
            for (key, before) in [("bag", old.bag), ("stock", old.stock), ("grind", old.grind), ("dose", old.dose), ("target_y", old.target_y), ("target_s", old.target_s)] {
                if let now = fields[key] as? Double, now != before { changed[key] = now }
            }
            for (key, path) in Self.textFields {
                if let value = fields[key] as? String, value != (old[keyPath: path] ?? "") { changed[key] = value }
            }
            for (key, path) in Self.numericFields {
                if let value = fields[key] as? Double, value != (old[keyPath: path] ?? 0) { changed[key] = value }
            }
            if let value = fields["estimated"] as? Bool, value != (old.estimated ?? false) { changed["estimated"] = value }
            guard changed.count > 1 else { return true }
            apply(changed, to: &next.cafes[i])
            if next.coffee?.id == id { next.coffee = next.cafes[i] }
            state = next
            if id < 0 { mergeIntoCreate(id, changed); persistState(); return true }
            return await post("/api/cafes", changed)
        } else {
            var create = fields
            create["id"] = nil
            create["creation_id"] = UUID().uuidString
            let tempID = Int.random(in: -Int.max ... -1)
            var coffee = Coffee(id: tempID, name: "")
            apply(create, to: &coffee)
            state?.cafes.append(coffee)
            if state?.coffee == nil { state?.coffee = coffee }
            return await post("/api/cafes", create, tempID: tempID)
        }
    }

    func choose(_ coffee: Coffee) async {
        // Same rule as the hub: the empty bag you leave goes to the archive.
        guard var next = state, let chosen = next.cafes.first(where: { $0.id == coffee.id }) else { return }
        if let old = next.coffee, old.id != chosen.id, old.finished { next.archiveBag(old.id) }
        next.coffee = chosen
        state = next
        if coffee.id < 0 { mergeIntoCreate(coffee.id, ["active": true]); persistState(); return }
        await post("/api/cafes", ["id": coffee.id, "active": true])
    }

    @discardableResult
    func delete(_ coffee: Coffee) async -> Bool {
        guard var next = state else { return false }
        next.cafes.removeAll { $0.id == coffee.id }
        next.archived?.removeAll { $0.id == coffee.id }
        if next.coffee?.id == coffee.id { next.coffee = next.cafes.first }
        state = next
        if coffee.id < 0 {
            if let i = pending.firstIndex(where: { $0.tempID == coffee.id }) {
                if pending[i].submitted == true { pending[i].deleteAfterCreate = true }
                else { pending.remove(at: i) }
            }
            mutation += 1
            persistState()
            return true
        }
        return await post("/api/cafes/delete?id=\(coffee.id)")
    }

    /// Archives a finished bag: it leaves the lists but keeps its settings and its shots.
    @discardableResult
    func archive(_ coffee: Coffee) async -> Bool {
        guard var next = state, next.archiveBag(coffee.id) else { return false }
        state = next
        if coffee.id < 0 { mergeIntoCreate(coffee.id, ["archived": true]); persistState(); return true }
        return await post("/api/cafes", ["id": coffee.id, "archived": true])
    }

    /// Takes a bag out of the archive. If it was empty, you bought it again: it starts full.
    func restore(_ coffee: Coffee) async {
        state?.archived?.removeAll { $0.id == coffee.id }
        var back = coffee
        back.archived = nil
        if back.finished { back.stock = back.bag ?? 250 }
        state?.cafes.append(back)
        if state?.coffee == nil { state?.coffee = back }
        if coffee.id < 0 { mergeIntoCreate(coffee.id, ["archived": false]); persistState(); return }
        await post("/api/cafes", ["id": coffee.id, "archived": false])
    }

    func chooseDrink(_ name: String) async {
        state?.drink = name
        await post("/api/settings", ["drink": name])
    }

    func correctDrink(_ shot: Shot, to name: String) async {
        guard Shot.drinks.contains(name), let i = shots.firstIndex(where: { $0.t == shot.t }),
              shots[i].drink != name || state?.milk_candidates?.contains(shot.t) == true else { return }
        if state?.milk_candidates?.contains(shot.t) == true { state?.milk_candidates = nil }
        var corrected = shots[i]
        corrected.inferred = nil
        corrected.b = name
        corrected.milk = corrected.isMilkDrink
        shots[i] = corrected
        if state?.last?.t == shot.t { state?.last = corrected }
        try? JSONEncoder().encode(shots).write(to: Self.shotsFile, options: .atomic)
        await post("/api/shots/drink?t=\(shot.t)&drink=\(name)")
    }

    /// Changes the language of the hub, the e-ink screen and the app.
    func setLanguage(_ code: String) async {
        lang = code
        await post("/api/settings", ["lang": code])
    }

    func confirm(_ shot: Shot) async {
        guard reachable, pending.isEmpty, unconfirmed.contains(where: { $0.t == shot.t }) else { return }
        unconfirmed.removeAll { $0.t == shot.t }
        await post("/api/shots/confirm?t=\(shot.t)")
    }

    /// Removes a shot counted by mistake; the hub gives the dose back to the stock.
    func delete(_ shot: Shot) async {
        guard shots.contains(where: { $0.t == shot.t }) || state?.last?.t == shot.t else { return }
        shots.removeAll { $0.t == shot.t }
        if state?.last?.t == shot.t { state?.last = shots.first }
        if let date = shot.date, Calendar.current.isDateInToday(date), let today = state?.today {
            state?.today = max(0, today - 1)
        }
        if let id = shot.c, let i = state?.cafes.firstIndex(where: { $0.id == id }), var c = state?.cafes[i] {
            c.stock = (c.stock ?? 0) + (shot.debit ?? shot.d ?? 0)
            state?.cafes[i] = c
            if state?.coffee?.id == id { state?.coffee = c }
        }
        try? JSONEncoder().encode(shots).write(to: Self.shotsFile, options: .atomic)
        await post("/api/shots/delete?t=\(shot.t)")
    }

    /// Average use over the last seven calendar days.
    func daysLeft(_ coffee: Coffee) -> Int? {
        let calendar = Calendar.current
        guard let since = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now)) else { return nil }
        let grams = shots.filter { $0.c == coffee.id && ($0.date ?? .distantPast) >= since }
            .reduce(0.0) { $0 + ($1.d ?? coffee.doseOrDefault) }
        guard grams > 0 else { return nil }
        return Int(7 * (coffee.stock ?? 0) / grams)
    }

    /// Recent shots of the same bag, with the same dose and setting.
    func comparableShots(for coffee: Coffee) -> [Shot] {
        Array(shots.lazy.filter { shot in
            guard shot.c == coffee.id, shot.g == coffee.grind, shot.d == coffee.doseOrDefault,
                  shot.partial != true, shot.manual != true, shot.target_s == coffee.target_s,
                  let y = shot.y, let seconds = shot.s, seconds > 0 else { return false }
            let target = shot.target_y ?? (coffee.doseOrDefault * 2)
            return abs(target - coffee.targetYield) < 0.1 && abs(y - target) <= 0.1 * target
        }.prefix(5))
    }

    /// Summary of the bags and the latest shots, given to the assistant as context.
    func context() -> String {
        var lines: [String] = []
        let grinder = Grinder.current
        if let c = state?.coffee {
            lines.append("Current coffee: \(c.name) (\(c.subtitle)), \(grinder.name) setting \(marks(c.grind ?? grinder.start)), dose \(fr(c.doseOrDefault)) g, \(Int(c.stock ?? 0)) g left. Target \(fr(c.targetYield)) g in \(c.target_s.map { fr($0) } ?? "25–30") s.")
            let comparable = comparableShots(for: c)
            if !comparable.isEmpty {
                let times = comparable.compactMap(\.s).map { fr($0) }.joined(separator: " / ")
                lines.append("Same bag, dose, grind and recipe, yield within ±10% of the target. Times in seconds, most recent first: " + times)
            }
            if let latest = state?.last, comparable.first?.t == latest.t, let next = latest.ng, let grind = c.grind {
                if next == grind {
                    lines.append("The hub recommends keeping this setting.")
                } else {
                    lines.append("The hub suggests going from \(marks(grind)) to \(marks(next)) on the \(grinder.name). Don't go further than that.")
                }
            }
            if let value = c.sensitivity, let n = c.sensitivity_n { lines.append("Estimated sensitivity of this bag: about \(fr(value)) seconds per mark (\(n) comparisons). Stay within the hub's cautious advice.") }
            if let best = favorite(for: c) { lines.append("Favourite shot of this bag: \(best.summary), \(rating(best))/5.") }
        }
        for c in state?.cafes ?? [] where c.id != state?.coffee?.id {
            lines.append("Other bag: \(c.name), grind \(marks(c.grind ?? grinder.start)), \(Int(c.stock ?? 0)) g left.")
        }
        for c in state?.archived ?? [] {
            lines.append("Finished bag (archived): \(c.name), grind \(marks(c.grind ?? grinder.start)).")
        }
        for bag in allBags {
            let facts = [bag.roaster, bag.region, bag.altitude, bag.variety, bag.process, bag.roast_level, bag.aromas, bag.notes]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            if !facts.isEmpty { lines.append("Profile of \(bag.name): \(facts). Methods: \(bag.recommendedMethods.joined(separator: ", ")).") }
            if bag.estimated == true { lines.append("\(bag.name): the grind is a first estimate, not tested yet.") }
        }
        if let favorite = buyAgain {
            lines.append("Worth buying again according to the ratings: \(favorite.name).")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM HH:mm"
        for s in shots.prefix(25) {
            let when = s.date.map(formatter.string) ?? "unknown date"
            if let taste = tastings[String(s.t)] {
                lines.append("Tasting notes on \(s.n ?? "this coffee"): \(taste.summary)")
            }
            lines.append("Shot \(when): \(s.n ?? "no coffee selected"), \(s.drink), dose \(s.d.map { fr($0) } ?? "?") g, \(s.summary), \(s.verdictText)\(rating(s) > 0 ? ", rated " + String(rating(s)) + "/5" : "")\(s.partial == true || s.y == nil ? ", not comparable" : "").")
        }
        return lines.isEmpty ? "Nothing recorded yet." : lines.joined(separator: "\n")
    }
}

// Latte photos: kept on the phone, one per shot.
enum LattePhotos {
    static func url(for shot: Shot) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("latte-\(shot.t).jpg")
    }
    static func exists(_ shot: Shot) -> Bool { FileManager.default.fileExists(atPath: url(for: shot).path) }
    static func save(_ data: Data, for shot: Shot) { try? data.write(to: url(for: shot), options: .atomic) }
}
