import Foundation

/// w[0] is sampled one second after the pump starts. The origin is the tare.
struct ExtractionTrace {
    let mass: [Double]
    let flow: [Double]
    let stop: Double?
    let firstDrop: Int?
    let timeRange: ClosedRange<Double>
    let goal: Double?
    var duration: Int { mass.count - 1 }

    init(_ shot: Shot) {
        let w = shot.w ?? []
        mass = [0] + w.map { max(0, Double($0) / 10) }
        flow = [0] + zip(mass, mass.dropFirst()).map { max(0, $1 - $0) }
        let usable = shot.partial != true && shot.manual != true
        stop = usable ? shot.s.flatMap { $0 > 0 && $0 <= Double(w.count) ? $0 : nil } : nil
        firstDrop = usable ? w.firstIndex(where: { $0 >= 1 }).map { $0 + 1 } : nil
        timeRange = shot.target_s.map { max(0,$0-2)...max(0,$0+2) } ?? 25...30
        goal = shot.target_y ?? shot.d.map { 2 * $0 }
    }

    func massAt(_ t: Double) -> Double {
        let clamped = min(max(0,t),Double(duration))
        let lo = Int(clamped), hi = min(duration,lo+1)
        return mass[lo] + (mass[hi]-mass[lo]) * (clamped - Double(lo))
    }
}

extension Hub {
    /// The best rating wins. Without a high rating, only an on-target shot counts.
    func benchmark(for shot: Shot) -> Shot? {
        guard let id = shot.c, let dose = shot.d, shot.partial != true, shot.manual != true else { return nil }
        let goal = shot.target_y ?? 2*dose
        let band = ExtractionTrace(shot).timeRange
        func score(_ other: Shot) -> Double? {
            guard other.c == id, other.t != shot.t, other.partial != true, other.manual != true,
                  let d = other.d, abs(d-dose) < 0.1, other.target_s == shot.target_s,
                  abs((other.target_y ?? d*2)-goal) < 0.1,
                  let y = other.y, abs(y-goal) <= 0.1*goal,
                  let s = other.s, let w = other.w, w.count > 1, Double(w.count) >= s else { return nil }
            let stars = rating(other)
            let taste = tastings[String(other.t)]?.taste
            let good = taste == .excellent || taste == .balanced
            guard stars == 0 || stars >= 4, stars > 0 || taste == nil || good else { return nil }
            guard stars >= 4 || good || band.contains(s) else { return nil }
            let quality = stars > 0 ? stars : (taste == .excellent ? 5 : good ? 4 : 0)
            return Double(quality)*100 - abs(y-goal) - abs(s-(band.lowerBound+band.upperBound)/2)
        }
        return shots.compactMap { candidate in score(candidate).map { (candidate,$0) } }
            .max { $0.1 < $1.1 }?.0
    }
}
