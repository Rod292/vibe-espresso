import SwiftUI

struct CoffeeForm: View {
    @Environment(Hub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CoffeeDraft
    @State private var saving = false
    @State private var rejected = false
    @State private var confirmDuplicate = false
    @State private var confirmDelete = false
    @State private var confirmArchive = false

    init(draft: CoffeeDraft) { _draft = State(initialValue: draft) }

    private var duplicate: Coffee? {
        guard draft.original == nil else { return nil }
        return draft.duplicate(in: hub.state?.cafes ?? [])
    }

    var body: some View {
        NavigationStack {
            Group {
                if draft.scan { CoffeeScanner(draft: $draft) }
                else { editor }
            }
            .navigationTitle(draft.original == nil ? L("Nouveau sachet", "New bag") : L("Modifier", "Edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler", "Cancel")) { dismiss() } }
                if !draft.scan {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Enregistrer", "Save")) {
                            if duplicate == nil { save() } else { confirmDuplicate = true }
                        }
                        .disabled(draft.coffee.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.issue != nil)
                        .confirmationDialog(L("Ce sachet existe déjà", "This bag already exists"), isPresented: $confirmDuplicate,
                                            titleVisibility: .visible) {
                            Button(L("Ajouter un autre sachet", "Add another bag")) { save(allowDuplicate: true) }
                            Button(L("Annuler", "Cancel"), role: .cancel) {}
                        } message: {
                            Text(L("Même nom et même poids. Le nouveau sachet aura son propre stock.", "Same name and bag size. The new bag will have its own stock."))
                        }
                    }
                }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .alert(L("Modification refusée", "Change rejected"), isPresented: $rejected) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(hub.syncError ?? L("Vérifie les données du sachet. Ta saisie a été conservée.", "Check the bag details. Your edits have been kept."))
        }
        .tint(.ink)
    }

    private var editor: some View {
        Form {
            Section {
                if draft.imported {
                    Label(L("Vérifie les champs lus. Le poids par défaut est 250 g et la dose par défaut 18 g.",
                            "Review the imported details. The default bag size is 250 g and the default dose is 18 g."),
                          systemImage: "doc.text.viewfinder").font(.bodyText(14))
                }
                TextField(L("Nom du café", "Coffee name"), text: $draft.coffee.name)
                TextField(L("Torréfacteur", "Roaster"), text: $draft.coffee.roaster.text)
                TextField(L("Pays d’origine", "Origin country"), text: $draft.coffee.origin.text)
                BagAmount(title: L("Poids du sachet", "Bag size"), value: $draft.coffee.bag, unit: "g")
                BagAmount(title: L("Reste", "Remaining"), value: $draft.coffee.stock, unit: "g")
                BagAmount(title: L("Prix du sachet", "Bag price"), value: $draft.coffee.price, unit: Lang.currency)
                if let cost = draft.coffee.doseCost, cost.isFinite {
                    Text(L("Par dose", "Per dose") + " · " + money(cost)).font(.mono())
                }
                if hub.reachable, hub.state?.sensors.scale == true,
                   let weight = hub.state?.live.weight_g, weight > 0, weight <= (draft.coffee.bag ?? 0) {
                    Button(L("Utiliser les \(fr(weight)) g de la balance", "Use \(fr(weight)) g from scale")) { draft.coffee.stock = weight }
                    Text(L("Tare le récipient vide avant de peser les grains.", "Tare the empty container before weighing beans.")).font(.footnote)
                }
                if let other = duplicate {
                    Label(L("Déjà en stock · \(other.name), \(fr(other.stock ?? 0)) g", "Already in stock · \(other.name), \(fr(other.stock ?? 0)) g"),
                          systemImage: "square.on.square").font(.bodyText(14))
                }
            } header: {
                Caps(L("Sachet", "Bag"))
            }
            if let issue = draft.issue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.bodyText(15))
            }
            RoastSection(draft: $draft)
            EspressoSection(draft: $draft)
            ProfileSection(coffee: $draft.coffee, imported: draft.imported)
            if let original = draft.original {
                Section {
                    Button(L("Archiver ce sachet", "Archive this bag")) { confirmArchive = true }
                        .confirmationDialog(L("Archiver \(original.name) ?", "Archive \(original.name)?"),
                                            isPresented: $confirmArchive, titleVisibility: .visible) {
                            Button(L("Archiver", "Archive")) { finish { await hub.archive(original) } }
                        } message: {
                            Text(L("Le stock et les réglages enregistrés seront conservés. Les modifications en cours seront ignorées.",
                                   "Saved stock and settings will be kept. Unsaved changes will be discarded."))
                        }
                    Button(L("Supprimer ce sachet", "Delete this bag"), role: .destructive) { confirmDelete = true }
                        .confirmationDialog(L("Supprimer \(original.name) ?", "Delete \(original.name)?"), isPresented: $confirmDelete,
                                            titleVisibility: .visible) {
                            Button(L("Supprimer", "Delete"), role: .destructive) { finish { await hub.delete(original) } }
                        } message: {
                            Text(L("Ses shots restent dans l’historique.", "Its shots stay in the history."))
                        }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: draft.coffee.bag) { before, after in
            if draft.original == nil && draft.coffee.stock == before { draft.coffee.stock = after }
        }
    }

    private func save(allowDuplicate: Bool = false) {
        var fields = draft.fields(estimate: hub.estimate(for: draft.preview).value)
        if allowDuplicate { fields["allow_duplicate"] = true }
        finish { await hub.save(fields, original: draft.original) }
    }

    private func finish(_ action: @escaping @MainActor () async -> Bool) {
        guard !saving else { return }
        saving = true
        Task {
            if await action() { dismiss() }
            else { saving = false; rejected = true }
        }
    }
}

private struct RoastSection: View {
    @Binding var draft: CoffeeDraft

    var body: some View {
        let preview = draft.preview
        Section {
            Picker(L("Torréfaction", "Roast level"), selection: $draft.coffee.roast_level.text) {
                Text(L("Inconnue", "Unknown")).tag("")
                Text(L("Claire", "Light")).tag("light")
                Text(L("Moyenne claire", "Medium-light")).tag("medium-light")
                Text(L("Moyenne", "Medium")).tag("medium")
                Text(L("Moyenne foncée", "Medium-dark")).tag("medium-dark")
                Text(L("Foncée", "Dark")).tag("dark")
            }
            Toggle(L("Date de torréfaction connue", "Known roast date"), isOn: $draft.hasRoast)
            if draft.hasRoast {
                DatePicker(L("Torréfié le", "Roasted on"), selection: $draft.roast, in: ...Date(), displayedComponents: .date)
            }
            DisclosureGroup(L("Fenêtre de dégustation", "Tasting window")) {
                Text(L("Jours après la torréfaction. À défaut, l’app estime une fenêtre selon le profil.",
                       "Days after roasting. When left blank, the app estimates the window from the roast.")).font(.footnote)
                BagAmount(title: L("Début", "Start"), value: $draft.coffee.rest_min, unit: L("j", "days"))
                BagAmount(title: L("Fin", "End"), value: $draft.coffee.rest_max, unit: L("j", "days"))
            }
        } footer: {
            let days = preview.windowDays
            Text([preview.windowLabel, L("Repère · J+\(days.0) à J+\(days.1)", "Guide · day \(days.0) to \(days.1)")].compactMap { $0 }.joined(separator: "  ·  "))
        }
    }
}

private struct EspressoSection: View {
    @Environment(Hub.self) private var hub
    @Binding var draft: CoffeeDraft

    var body: some View {
        let estimate = hub.estimate(for: draft.preview)
        let grind = draft.followEstimate ? estimate.value : (draft.coffee.grind ?? Grinder.current.start)
        Section {
            Stepper {
                LabeledContent(Grinder.current.name, value: marks(grind))
            } onIncrement: { adjust(grind + Grinder.current.step) }
              onDecrement: { adjust(grind - Grinder.current.step) }
            if draft.followEstimate {
                Text(estimate.reason + " " + L("Confiance", "Confidence") + " · " + estimate.confidence)
                    .font(.bodyText(14)).foregroundStyle(Color.mute)
            } else {
                Button(L("Utiliser l’estimation · \(marks(estimate.value))", "Use estimate · \(marks(estimate.value))")) {
                    draft.followEstimate = true
                }
            }
            Stepper {
                LabeledContent("Dose", value: "\(fr(draft.coffee.doseOrDefault)) g")
            } onIncrement: { draft.coffee.dose = min(30, draft.coffee.doseOrDefault + 0.5) }
              onDecrement: { draft.coffee.dose = max(5, draft.coffee.doseOrDefault - 0.5) }
            DisclosureGroup(L("Recette espresso", "Espresso recipe")) {
                BagAmount(title: L("En tasse", "Yield"), value: $draft.coffee.target_y, unit: "g")
                BagAmount(title: L("Durée", "Time"), value: $draft.coffee.target_s, unit: "s")
                Button(L("Revenir à 1:2 et 25–30 s", "Reset to 1:2 and 25–30 s")) {
                    draft.coffee.target_y = nil
                    draft.coffee.target_s = nil
                }
            }
            Text("\(fr(draft.coffee.doseOrDefault)) g → \(fr(draft.coffee.targetYield)) g · \(draft.coffee.target_s.map { fr($0, 0) } ?? "25–30") s")
                .font(.mono(14))
        } header: {
            Caps(draft.followEstimate ? L("Départ estimé", "Starting estimate") : L("Mouture", "Grind"))
        } footer: {
            Text(Grinder.current.lower_is_finer
                 ? L("Ajuste un petit cran à la fois. Un chiffre plus bas donne une mouture plus fine.",
                     "Adjust one small step at a time. A lower number gives a finer grind.")
                 : L("Ajuste un petit cran à la fois. Un chiffre plus haut donne une mouture plus fine.",
                     "Adjust one small step at a time. A higher number gives a finer grind."))
        }
    }

    private func adjust(_ value: Double) {
        draft.followEstimate = false
        draft.coffee.grind = min(30, max(0, value))
    }
}

private struct BagAmount: View {
    let title: String
    @Binding var value: Double?
    let unit: String

    var body: some View {
        LabeledContent(title) {
            TextField("—", value: $value, format: .number.grouping(.never).precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(minWidth: 48, maxWidth: 100)
                .accessibilityLabel(title + " · " + unit)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}

private extension Optional where Wrapped == String {
    var text: String {
        get { self ?? "" }
        set { self = newValue.isEmpty ? nil : newValue }
    }
}

private struct ProfileSection: View {
    @Binding var coffee: Coffee
    let imported: Bool

    private func title(_ method: String) -> String {
        switch method {
        case "Filter": L("Filtre", "Filter")
        case "French Press": L("Piston", "French press")
        default: method
        }
    }

    var body: some View {
        Section {
            DisclosureGroup(L("Terroir et grain", "Origin and bean")) {
                TextField(L("Région ou ferme", "Region or farm"), text: $coffee.region.text)
                TextField(L("Variété", "Variety"), text: $coffee.variety.text)
                TextField(L("Procédé", "Process"), text: $coffee.process.text)
                TextField(L("Altitude en mètres", "Altitude in metres"), text: $coffee.altitude.text)
                TextField(L("Calibre du grain", "Bean size"), text: $coffee.bean_size.text)
            }
            DisclosureGroup(L("Arômes et profil", "Aromas and profile")) {
                TextField(L("Arômes séparés par des virgules", "Comma-separated aromas"), text: $coffee.aromas.text, axis: .vertical)
                ProfileScale(label: L("Acidité", "Acidity"), score: $coffee.acidity)
                ProfileScale(label: L("Corps", "Body"), score: $coffee.body)
                ProfileScale(label: L("Sucrosité", "Sweetness"), score: $coffee.sweetness)
            }
            DisclosureGroup(L("Méthodes et filtre", "Methods and filter")) {
                ForEach(CoffeeDraft.methods, id: \.self) { method in
                    let selected = stated.contains(method)
                    Button {
                        var updated = stated
                        if selected { updated.removeAll { $0 == method } }
                        else { updated.append(method) }
                        coffee.methods = updated.isEmpty ? nil : updated.joined(separator: ", ")
                    } label: {
                        Label(title(method), systemImage: selected ? "checkmark.square.fill" : "square")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Caps(L("Recette filtre", "Filter recipe"))
                BagAmount(title: L("Café", "Coffee"), value: $coffee.filter_g, unit: "g")
                BagAmount(title: L("Eau", "Water"), value: $coffee.filter_ml, unit: "ml")
                BagAmount(title: L("Durée", "Time"), value: $coffee.filter_s, unit: "s")
            }
            DisclosureGroup(L("Lien et notes", "Link and notes")) {
                TextField(L("Fiche du torréfacteur", "Roaster’s product page"), text: $coffee.source.text)
                    .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField(L("Conseils et notes", "Advice and notes"), text: $coffee.notes.text, axis: .vertical).lineLimit(2...8)
            }
        } header: {
            Caps(imported ? L("Détails à vérifier", "Review details") : L("Détails facultatifs", "Optional details"))
        } footer: {
            Text((stated.isEmpty ? L("Suggestions", "Suggested") : L("Méthodes", "Methods")) + " · " +
                 coffee.recommendedMethods.map(title).joined(separator: ", "))
        }
    }

    private var stated: [String] {
        (coffee.methods ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

private struct ProfileScale: View {
    let label: String
    @Binding var score: Double?

    var body: some View {
        Picker(label, selection: $score) {
            Text("—").tag(nil as Double?)
            ForEach(1...5, id: \.self) { value in Text("\(value)/5").tag(Double(value) as Double?) }
        }
    }
}
