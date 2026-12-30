// 노선·차량·목표 정류장이 바뀔 때만 새로 시작합니다. 같은 위치를 여러 번 받아도 한 번만 알립니다.
struct TripAlerts {
    private var notified = 6
    var arrived: Bool { notified == 0 }

    mutating func shouldNotify(left: Int, steps: [Int], stale: Bool) -> Bool {
        guard !stale, (0...5).contains(left), left < notified,
              left == 0 || steps.contains(left) else { return false }
        notified = left
        return true
    }
}
