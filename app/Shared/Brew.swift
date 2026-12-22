import ActivityKit
import Foundation

struct Brew: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var grams: Int?
        var seconds: Int
    }
    var name: String
    var goal: Int
    var english: Bool? = nil
}
