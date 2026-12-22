import SwiftUI
import UniformTypeIdentifiers

struct Archive: Codable, Sendable {
    let format: Int
    let created: Date
    let state, journal: Data
    let ratings: [String:Int]
    let tastes: [String:Tasting]
    let care: Data?
    let budget: Double
    var photos: [String:Data] = [:]
}

enum Vault {
    static let folder = URL.applicationSupportDirectory.appending(path:"Snapshots",directoryHint:.isDirectory)
    static let queue = DispatchQueue(label:"cafe.backup",qos:.utility)
    static func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    @MainActor static func snapshot(_ hub:Hub, completion: ((String?) -> Void)? = nil) {
        guard let state = hub.rawState, let journal = hub.rawJournal, hub.pending.isEmpty,
              hub.state?.storage_error != true, hub.state?.mode != "running" else {
            completion?(L("Attends une synchronisation complète au repos.", "Wait for a complete sync while idle.")); return
        }
        let prefs = UserDefaults.standard
        var item = Archive(format:1,created:.now,state:state,journal:journal,ratings:hub.ratings,tastes:hub.tastings,
                           care:prefs.data(forKey:"cafe.care.v1"),budget:prefs.double(forKey:"monthlyBeanBudget"))
        let pictures = hub.shots.filter(LattePhotos.exists).map { (String($0.t), LattePhotos.url(for:$0)) }
        queue.async {
            do {
                for (id,file) in pictures { item.photos[id] = try Data(contentsOf:file) }
                let fm = FileManager.default
                try fm.createDirectory(at:folder,withIntermediateDirectories:true)
                let date = item.created.formatted(.iso8601.year().month().day())
                let file = folder.appending(path:"Cafe-\(date).json")
                try JSONEncoder().encode(item).write(to:file,options:[.atomic,.completeFileProtectionUnlessOpen])
                for old in files().dropFirst(7) { try? fm.removeItem(at:old) }
                DispatchQueue.main.async { completion?(nil) }
            } catch { DispatchQueue.main.async { completion?(error.localizedDescription) } }
        }
    }

    static func csv(_ shots:[Shot]) throws -> URL {
        var lines = ["date,coffee,drink,dose_g,yield_g,seconds,grind,cost"]
        for s in shots {
            func safe(_ text:String) -> String {
                let prefix = "=+-@\t\r\n".contains(text.first ?? " ") ? "'" : ""
                return "\"" + prefix + text.replacingOccurrences(of:"\"",with:"\"\"") + "\""
            }
            let values = [s.d,s.y,s.s,s.g,s.cost].map { $0.map { String($0) } ?? "" }
            let first = [Date(timeIntervalSince1970:Double(s.t)).ISO8601Format(),safe(s.n ?? ""),safe(s.drink)]
            lines.append((first + values).joined(separator:","))
        }
        let url = URL.temporaryDirectory.appending(path:"Cafe.csv")
        try lines.joined(separator:"\r\n").write(to:url,atomically:true,encoding:.utf8)
        return url
    }
    @MainActor static func merge(_ a:Archive, into hub:Hub) throws {
        guard a.format == 1, a.budget.isFinite, a.budget >= 0,
              a.ratings.values.allSatisfy({ (0...5).contains($0) }) else { throw CocoaError(.fileReadCorruptFile) }
        let shots = try JSONDecoder().decode([Shot].self,from:a.journal)
        for shot in shots where shot.k == nil && !LattePhotos.exists(shot) {
            if let data = a.photos[String(shot.t)], data.starts(with:[255,216]) {
                try data.write(to:LattePhotos.url(for:shot),options:.withoutOverwriting)
            }
        }
        hub.tastings.merge(a.tastes) { current,_ in current }
        hub.ratings.merge(a.ratings) { current,_ in current }
        let p = UserDefaults.standard
        p.set(hub.ratings,forKey:"ratings")
        if p.data(forKey:"cafe.care.v1") == nil, let care = a.care { p.set(care,forKey:"cafe.care.v1") }
        if p.double(forKey:"monthlyBeanBudget") == 0 { p.set(a.budget,forKey:"monthlyBeanBudget") }
    }
}

struct VaultView: View {
    @Environment(Hub.self) private var hub
    @State private var files = Vault.files()
    @State private var csv: URL?
    @State private var picking = false
    @State private var selected: Archive?
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        Form {
            Section {
                Button(L("Sauvegarder maintenant", "Back up now")) {
                    busy = true
                    Task {
                        hub.rawJournal = nil
                        await hub.refreshState()
                        if hub.reachable { await hub.refreshShots() }
                        Vault.snapshot(hub) { error in
                            files = Vault.files(); busy = false
                            message = error ?? L("Sauvegarde créée.", "Backup created.")
                        }
                    }
                }.disabled(busy)
                if let csv { ShareLink(L("Exporter les extractions · CSV","Export shots · CSV"),item:csv) }
                Button(L("Importer une sauvegarde", "Import a backup")) { picking = true }
                if let message { Text(message).font(.footnote) }
            } footer: {
                Text(L("Les 7 derniers jours sauvegardés restent sur cet iPhone. Exporte le fichier JSON avec ses photos vers Fichiers pour le conserver ailleurs.", "The last 7 saved days stay on this iPhone. Share a JSON file including photos to Files for an external copy."))
            }
            Section("JSON") {
                ForEach(files,id:\.self) { url in ShareLink(url.lastPathComponent,item:url) }
            }
        }.navigationTitle(L("Sauvegardes","Backups"))
        .task { do { csv = try Vault.csv(hub.shots) } catch { message = error.localizedDescription } }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let a = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:url))
                guard a.format == 1 else { throw CocoaError(.fileReadCorruptFile) }
                selected = a
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog(L("Compléter les données locales ?", "Fill missing local data?"),isPresented:Binding(get:{selected != nil},set:{ if !$0 { selected = nil } }),titleVisibility:.visible,presenting:selected) { a in
            Button(L("Importer", "Import")) {
                do { try Vault.merge(a,into:hub); message = L("Import terminé.", "Import complete.") }
                catch { message = error.localizedDescription }
            }
        } message: { a in
            Text(L("Ajoute les notes et photos manquantes du \(a.created.formatted()). Récupère le budget et l’entretien si absents. Le journal et le stock du Dial restent intacts.", "Adds missing ratings and photos from \(a.created.formatted()). Restores budget and care if absent. Dial history and stock stay unchanged."))
        }
    }
}
