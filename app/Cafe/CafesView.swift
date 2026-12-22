import SwiftUI

struct CafesView: View {
    @Environment(Hub.self) private var hub
    @State private var editing: CoffeeDraft?
    @State private var library = false
    @State private var showArchived = false
    @State private var deleting: Coffee?

    var body: some View {
        let cafes = hub.state?.cafes ?? []
        let total = Int(cafes.reduce(0) { $0 + ($1.stock ?? 0) })
        VStack(spacing: 0) {
            TopBar(pill: L("Mes cafés", "My coffees"), detail: "\(total) g") {
                Button(L("Bibliothèque", "Library")) { library = true }
                    .font(.mono(12, bold: true)).frame(minHeight: 44).fixedSize(horizontal: true, vertical: false)
            }
            OfflineBanner()
            ScrollView {
                VStack(spacing: 0) {
                    addButtons.padding(20)
                    ForEach(cafes) { coffee in
                        row(coffee, active: coffee.id == hub.state?.coffee?.id)
                    }
                    archives
                }
            }
        }
        .sheet(item: $editing) { draft in CoffeeForm(draft: draft) }
        .sheet(isPresented: $library) { CoffeeLibrary() }
        .confirmationDialog(L("Supprimer \(deleting?.name ?? "") ?", "Delete \(deleting?.name ?? "")?"),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { coffee in
            Button(L("Supprimer", "Delete"), role: .destructive) { Task { await hub.delete(coffee) } }
        } message: { _ in
            Text(L("Ses shots restent dans l'historique.", "Its shots stay in the history."))
        }
    }

    /// Finished bags, folded at the bottom of the list.
    @ViewBuilder private var archives: some View {
        let old = hub.state?.archived ?? []
        if !old.isEmpty {
            Button { showArchived.toggle() } label: {
                HStack {
                    Caps(L("Archives · \(old.count)", "Archived bags · \(old.count)"))
                    Spacer()
                    Text(showArchived ? "−" : "+").font(.mono(16, bold: true)).foregroundStyle(Color.mute)
                }
                .padding(.horizontal, 20).frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showArchived {
                ForEach(old) { coffee in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(coffee.name).font(.title(18)).lineLimit(1)
                            Text(L("MOUTURE \(fr(coffee.grind ?? 0))", "GRIND \(fr(coffee.grind ?? 0))")).font(.mono(12))
                        }
                        Spacer(minLength: 8)
                        Button(L("Supprimer", "Delete")) { deleting = coffee }.font(.mono(12, bold: true)).foregroundStyle(Color.mute).frame(minHeight: 44)
                        Button(L("Reprendre", "Restore")) { Task { await hub.restore(coffee) } }.buttonStyle(BoxButtonStyle())
                    }
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .overlay(alignment: .top) { Rectangle().fill(Color.ink.opacity(0.2)).frame(height: 1) }
                }
            }
        }
    }

    private var addButtons: some View {
        VStack(spacing: 10) {
            Button { editing = CoffeeDraft() } label: {
                Text(L("Nouveau sachet", "New bag")).frame(maxWidth: .infinity)
            }
            .buttonStyle(BoxButtonStyle(filled: true))
            Button { editing = CoffeeDraft(scan: true) } label: {
                Label(L("Photo ou lien du café", "Photo or coffee link"), systemImage: "viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BoxButtonStyle())
        }
    }

    @ViewBuilder private func row(_ coffee: Coffee, active: Bool) -> some View {
        let ink: Color = active ? .paper : .ink
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if active { Caps(L("En cours", "Current"), color: .paper) }
                    Text(coffee.name).font(.title(28)).lineLimit(2)
                    if !coffee.subtitle.isEmpty { Text(coffee.subtitle).font(.bodyText(14)) }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing) {
                    Text(fr(coffee.grind ?? 0)).font(.doto(46))
                    if coffee.estimated == true { Caps(L("Estimé", "Estimate"), color: ink) }
                }
            }
            if let window = coffee.windowLabel {
                Label(window, systemImage: "calendar").font(.bodyText(14))
            }
            if !coffee.aromaList.isEmpty {
                Text(coffee.aromaList.joined(separator: " · ")).font(.bodyText(15)).lineLimit(2)
            }
            HStack(spacing: 12) {
                StockBar(fill: coffee.fill, color: ink)
                Text("\(Int((coffee.stock ?? 0).rounded())) g").font(.mono(15, bold: true))
            }
            HStack {
                Text("\(fr(coffee.doseOrDefault)) g → \(fr(coffee.targetYield)) g")
                Spacer()
                if let days = hub.daysLeft(coffee) {
                    Text(L("≈ \(days) j de réserve", "≈ \(days) days left"))
                }
            }.font(.mono(13))
            if let best = hub.favorite(for: coffee) {
                Text(L("Ton favori · ", "Top rated · ") + best.summary).font(.bodyText(14))
            }
            ViewThatFits(in: .horizontal) {
                HStack { supply(coffee); Spacer(); actions(coffee, active: active) }
                VStack(alignment: .leading) { supply(coffee); actions(coffee, active: active) }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .foregroundStyle(ink).background(active ? Color.ink : Color.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ink).frame(height: 1) }
    }

    private func supply(_ coffee: Coffee) -> some View {
        HStack {
                if coffee.isLow {
                    Text(coffee.finished ? L("TERMINÉ", "FINISHED") : L("À RACHETER", "REORDER")).font(.mono(12, bold: true)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Color.accent)
                }
                Text(coffee.cupsLeft == 1 ? L("ENCORE 1 CAFÉ", "1 COFFEE LEFT") : L("ENCORE \(coffee.cupsLeft) CAFÉS", "\(coffee.cupsLeft) COFFEES LEFT")).font(.mono(12))
        }.fixedSize(horizontal: true, vertical: false)
    }

    private func actions(_ coffee: Coffee, active: Bool) -> some View {
        HStack {
                if !active {
                    Button(L("Choisir", "Select")) { Task { await hub.choose(coffee) } }.buttonStyle(BoxButtonStyle())
                }
                Button(L("Modifier", "Edit")) { editing = CoffeeDraft(coffee) }
                    .buttonStyle(BoxButtonStyle(filled: active))
                    .overlay(Rectangle().strokeBorder(active ? Color.paper : .clear, lineWidth: 2))
        }.fixedSize(horizontal: true, vertical: false)
    }
}
