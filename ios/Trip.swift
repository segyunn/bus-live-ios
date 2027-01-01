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
        var compactPhase: Int? = nil
        var etaSeconds: Int? = nil
        var etaEstimated: Bool? = nil
        var etaSampleAt: Date? = nil
        var boarding: Bool? = nil
        // 목표역의 하차 방향. 기존 실시간 현황 상태와 호환되도록 선택값으로 전달합니다.
        var doorSide: String? = nil
        var routeNumber: String? = nil
        var routeEndpoints: String? = nil
        var routeRail: Bool? = nil
        var compact: String { left == 0 ? "도착" : "\(left)개" }
    }
    var number: String
    var endpoints: String
    var rail: Bool? = nil // 지하철이면 true
    static func freshSeconds(_ rail: Bool) -> TimeInterval { rail ? 60 : 25 }
}
