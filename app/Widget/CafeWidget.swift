import SwiftUI
import WidgetKit
import AppIntents

struct DialAddress: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Café"
    @Parameter(title: "Dial address", default: "espresso-hub.local")
    var host: String
}
import ActivityKit

struct BagEntry: TimelineEntry {
    var date = Date()
    var name: String
    var stock: Double?
    var grind: Double?
    var language: String?
    var grinder: String?
    var decimals = 1
}
struct BagProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BagEntry { BagEntry(name: "Café", stock: 232, grind: 15) }
    func snapshot(for configuration:DialAddress,in context: Context) async -> BagEntry { placeholder(in:context) }
    struct Payload: Decodable {
        struct Bag: Decodable { var name: String; var stock, grind: Double? }
        struct Grinder: Decodable { var name: String; var decimals: Int }
        var coffee: Bag?
        var grinder: Grinder?
        var lang: String?
    }
    func timeline(for configuration:DialAddress,in context:Context) async -> Timeline<BagEntry> {
            var entry = BagEntry(name:String(localized:"Café · offline"))
            for host in [configuration.host] {
                guard !host.contains("/"), !host.contains("@") else { break }
                guard let endpoint = URL(string:"http://\(host)/api/state"),
                      let response = try? await URLSession.shared.data(for: URLRequest(url:endpoint,timeoutInterval:4)),
                      let data = try? JSONDecoder().decode(Payload.self, from:response.0) else { continue }
                entry = BagEntry(name:data.coffee?.name ?? "Café", stock:data.coffee?.stock, grind:data.coffee?.grind,language:data.lang,grinder:data.grinder?.name,decimals:data.grinder?.decimals ?? 1)
                break
            }
            return Timeline(entries:[entry],policy:.after(.now.addingTimeInterval(900)))
    }
}
struct StockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind:"CafeStock", intent:DialAddress.self, provider:BagProvider()) { entry in
            VStack(alignment:.leading,spacing:4) {
                HStack { Image(systemName:"cup.and.saucer.fill").foregroundStyle(.orange); Spacer(); Text(entry.date,style:.time).font(.caption.monospaced()) }
                Text(entry.name).font(.headline).lineLimit(2).minimumScaleFactor(0.75)
                if let stock = entry.stock { Text("\(Int(stock)) g").font(.title.bold().monospacedDigit()) }
                if let grind = entry.grind { Text("\(entry.grinder ?? "Grind") · \(grind,specifier:"%.\(entry.decimals)f")").font(.caption.monospaced()) }
            }.environment(\.locale, entry.language.map { Locale(identifier:$0) } ?? .current).containerBackground(.background,for:.widget)
        }.configurationDisplayName("Café").description("Active bag, stock and grind, on the machine’s Wi-Fi.").supportedFamilies([.systemSmall,.systemMedium])
    }
}
struct LiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for:Brew.self) { c in
            HStack {
                VStack(alignment:.leading) {
                    Text(c.attributes.name).bold()
                    Text(c.isStale ? (c.attributes.english.map { $0 ? "Open Café" : "Ouvrir Café" } ?? String(localized:"Open Café")) : "\(c.state.seconds) s").monospacedDigit()
                }
                Spacer()
                Text("\(c.isStale ? "–" : c.state.grams.map(String.init) ?? "–") / \(c.attributes.goal) g").font(.title2.bold())
            }.padding()
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { Text(c.attributes.name) }
                DynamicIslandExpandedRegion(.bottom) { Text(c.isStale ? (c.attributes.english.map { $0 ? "Open Café" : "Ouvrir Café" } ?? String(localized:"Open Café")) : "\(c.state.seconds) s · \(c.state.grams.map(String.init) ?? "–") / \(c.attributes.goal) g") }
            } compactLeading: { Image(systemName:"cup.and.saucer.fill").foregroundStyle(.orange) }
            compactTrailing: { Text(c.isStale ? "–" : "\(c.state.seconds)s") }
            minimal: { Image(systemName:"cup.and.saucer.fill") }
        }
    }
}
@main struct CafeWidgets: WidgetBundle {
    var body: some Widget { StockWidget(); LiveWidget() }
}
