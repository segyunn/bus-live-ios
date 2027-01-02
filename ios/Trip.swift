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
        // 현재 위치와 번갈아 보여줄 환승 안내. 남은 시간은 그릴 때 transferAt 으로 계산해요.
        var transfer: String? = nil
        var transferShort: Bool? = nil
        var transferStops: [Int]? = nil
        var transferLine: String? = nil
        var transferColor: String? = nil
        var transferAt: [Date]? = nil
        var rotation: Int? = nil
        // 3초 칸이 시작되고 1초 뒤에 켜요. 켜지면 긴 글씨가 왼쪽 부분에서 오른쪽 부분으로 옮겨가요.
        var slid: Bool? = nil
        var nameStep: Int? = nil
        var compact: String { left == 0 ? "도착" : "\(left)개" }
    }
    var number: String
    var endpoints: String
    var rail: Bool? = nil // 지하철이면 true
    static func freshSeconds(_ rail: Bool) -> TimeInterval { rail ? 60 : 25 }
}
