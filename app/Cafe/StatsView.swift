import SwiftUI

private enum StatsPage: CaseIterable {
    case overview, stock, gallery, care
    var title: String {
        switch self {
        case .overview: L("Bilan", "Overview")
        case .stock: L("Stock", "Stock")
        case .gallery: "Latte art"
        case .care: L("Entretien", "Care")
        }
    }
}

enum StatsPeriod: Int, CaseIterable {
    case week = 7, month = 30, quarter = 90, all = 0

    var title: String { self == .all ? L("Tout", "All") : String(rawValue) + L(" j", " d") }
    func start(on date: Date) -> Date {
        if self == .all { return .distantPast }
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: 1 - rawValue, to: cal.startOfDay(for: date)) ?? date
    }
}

struct StatsView: View {
    @Environment(Hub.self) private var hub
    @State private var page: StatsPage = .overview
    @State private var period: StatsPeriod = .month

    var body: some View {
        VStack(spacing: 0) {
            TopBar(pill: L("Statistiques", "Stats"), detail: page.title) { EmptyView() }
            Picker(L("Section", "Section"), selection: $page) {
                ForEach(StatsPage.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 12)
            ScrollView {
                OfflineBanner()
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    switch page {
                    case .overview:
                        StatsOverview(period: $period, now: context.date)
                    case .stock:
                        StatsStock(now: context.date)
                    case .gallery:
                        StatsGallery(shots: hub.shots)
                    case .care:
                        StatsCare(now: context.date)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 32)
            }
            .id(page)
            .refreshable { await hub.refreshShots() }
        }
        .environment(\.locale, Lang.locale)
        .tint(Color.ink)
    }
}

struct StatsHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().frame(height: 2)
            Text(title).font(.title(23)).accessibilityAddTraits(.isHeader)
        }.padding(.top, 8)
    }
}
