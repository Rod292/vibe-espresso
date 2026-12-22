// Regression test for access conflicts on Hub.state. Test files stay in a temporary folder.
import Foundation

enum Lang { static var en = false; static var currency = "€" }
func L(_ fr: String, _ en: String) -> String { fr }

@main struct BagActions {
    @MainActor static func main() async throws {
        let hub = Hub()
        hub.reachable = false
        let fixture = #"{"mode":"idle","machine":"off","today":0,"sensors":{"imu":true,"scale":false,"plug":true},"live":{},"cafes":[{"id":2,"name":"A","stock":74},{"id":4,"name":"B","stock":36}],"archived":[{"id":1,"name":"C","archived":true}]}"#
        var state = try JSONDecoder().decode(HubState.self, from: Data(fixture.utf8))
        let a = state.cafes[0], b = state.cafes[1]
        state.coffee = b
        hub.state = state
        if CommandLine.arguments.contains("save") {
            await hub.save(["id": b.id, "name": "B2"], original: b)
            precondition(hub.state?.coffee?.name == "B2" && hub.state?.cafes.last?.name == "B2")
        }
        await hub.archive(b)
        precondition(hub.state?.coffee == a && hub.state?.archived?.map(\.id) == [4,1])
        precondition(hub.state?.archived?.first?.stock == 36)
        let count = hub.pending.count
        await hub.archive(b)
        precondition(hub.pending.count == count)
        await hub.archive(a)
        precondition(hub.state?.coffee == nil && hub.state?.cafes.isEmpty == true)
        await hub.restore(a)
        precondition(hub.state?.coffee == a)
        await hub.restore(b)
        await hub.archive(b)
        precondition(hub.state?.coffee == a)
        await hub.restore(b)
        await hub.choose(b)
        await hub.delete(b)
        precondition(hub.state?.coffee == a)
        state.cafes[1].stock = 0
        state.coffee = state.cafes[1]
        state.archived = nil
        hub.state = state
        await hub.choose(a)
        precondition(hub.state?.cafes == [a] && hub.state?.archived?.first?.id == b.id)
        await hub.save(["name":"New", "stock":250.0])
        let temp = hub.state!.cafes.last!
        await hub.archive(temp)
        let reloaded = Hub()
        precondition(reloaded.state?.archived?.first?.id == temp.id && reloaded.pending.last?.tempID == temp.id)
        var sample = Coffee(id: 9, name: "Sample", bag: 250, roast_level: "light",
                            aromas: "Chocolat, Mangue, chocolat", price: 10)
        precondition(sample.doseCost == 0.72 && sample.aromaList == ["Chocolat", "Mangue"])
        precondition(sample.recommendedMethods.contains("Filter"))
        hub.shots = []
        precondition(hub.estimate(for: sample).value == 14.5)
        hub.shots = [Shot(t: 101, c: 2, g: 6, d: 18, s: 26, y: 36, partial: true),
                     Shot(t: 100, c: 2, g: 11, d: 18, s: 26, y: 36),
                     Shot(t: 99, c: 4, g: 13, d: 18, s: 27, y: 37)]
        hub.state = state
        precondition(hub.estimate(for: sample).value == 11.5)
        // Another grinder: clicks, and a higher number that grinds finer.
        state.grinder = Grinder(name: "Clicks", min: 60, max: 130, step: 1, nudge: 2, start: 95, decimals: 0, lower_is_finer: false)
        hub.state = state
        let saved = hub.shots
        hub.shots = []
        precondition(hub.estimate(for: sample).value == 97)          // light roast: finer
        let slow = Shot(t: 200, g: 100, v: 1, ng: 98), limit = Shot(t: 201, g: 130, v: -1, ng: 130)
        precondition(slow.step == "-2" && limit.step == "+2" && slow.summary.hasSuffix("100"))
        precondition(hub.context().contains("Clicks setting"))
        hub.shots = saved
        state.grinder = Grinder()
        hub.state = state
        sample.name = "A"
        precondition(hub.estimate(for: sample).value == 11)
        print("OK • price, aromas, methods, first grind, partial readings left out")
        print("OK • save, archive, restore, select, delete, offline cache, other grinders")
    }
}
