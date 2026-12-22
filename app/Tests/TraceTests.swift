import Foundation
enum Lang { static var en = false; static var currency = "€" }
func L(_ fr:String,_ en:String) -> String { fr }
@main struct TraceTests {
    @MainActor static func main() throws {
        let s = Shot(t: 123,c:9,g:15,d:18,s:24.7,y:37.3,target_y:36,fm:3.27,w:[0,0,0,0,24,40,52,63,75,87,101,115,131,149,167,186,206,228,250,271,293,316,341,363,372,373,373])
        let trace = ExtractionTrace(s)
        precondition(trace.duration == 27 && trace.firstDrop == 5 && trace.mass[5] == 2.4)
        precondition(trace.flow[5] == 2.4 && trace.timeRange == 25...30)
        precondition(abs(trace.massAt(24.7)-36.93) < 0.001 && trace.mass.last == 37.3)
        let hub = Hub()
        var candidate = s
        candidate.t = 124
        candidate.s = 26
        hub.shots = [candidate,s]
        precondition(hub.benchmark(for:s)?.t == 124)
        candidate.d = 19; hub.shots = [candidate]; precondition(hub.benchmark(for:s) == nil)
        candidate.d = 18; candidate.c = 10; hub.shots = [candidate]; precondition(hub.benchmark(for:s) == nil)
        candidate.c = 9; candidate.target_s = 32; hub.shots = [candidate]; precondition(hub.benchmark(for:s) == nil)
        candidate.target_s = nil; candidate.partial = true; hub.shots = [candidate]
        precondition(ExtractionTrace(candidate).firstDrop == nil && ExtractionTrace(candidate).stop == nil)
        precondition(hub.benchmark(for:s) == nil)
        if let file = CommandLine.arguments.dropFirst().first {
            let shots = try JSONDecoder().decode([Shot].self,from:Data(contentsOf:URL(fileURLWithPath:file)))
            hub.shots = shots.filter { ($0.w?.count ?? 0)>1 && $0.k == nil }
            var referenceCount = 0
            for shot in hub.shots {
                let t = ExtractionTrace(shot)
                precondition(t.mass.first == 0 && t.mass.count == t.flow.count && t.duration == shot.w?.count)
                for i in 1...t.duration {
                    precondition(abs(t.massAt(Double(i)) - Double(shot.w![i-1])/10)<0.001)
                }
                if let b = hub.benchmark(for:shot) {
                    precondition(b.c == shot.c && b.t != shot.t && b.target_s == shot.target_s)
                    referenceCount += 1
                }
            }
            print("curves",hub.shots.count,"with benchmark",referenceCount)
        }
        print("OK • origin, flow, stop, drips, recipe and comparison")
    }
}
