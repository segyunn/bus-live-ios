import ActivityKit
import Foundation

struct Trip: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var left: Int
        var eta: String
        var status, target: String
        var diagram: RouteDiagram
        var tick: Int
        var checkedAt: Date?
        var stale: Bool?
        var alternate: Bool? = nil
        var compact: String { left == 0 ? "도착" : left == 1 ? "곧 도착" : "\(left)개" }
    }
    var number: String
    var endpoints: String
    var rail: Bool? = nil // 지하철이면 true
    static func freshSeconds(_ rail: Bool) -> TimeInterval { rail ? 60 : 25 }
}
