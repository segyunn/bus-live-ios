@main struct CheckAlerts {
    static func main() {
        // 탭 이동과 재연결로 같은 정거장을 다시 읽어도 선택한 시점과 실제 도착 시에만 한 번씩 알립니다.
        for steps in [[1], [2], [3], [1, 3], [2, 3], [1, 2], [1, 2, 3]] {
            var alerts = TripAlerts()
            var sent: [Int] = []
            for left in [5, 4, 3, 3, 2, 3, 2, 1, 1, 0, 0] {
                precondition(!alerts.shouldNotify(left: left, steps: steps, stale: true))
                if alerts.shouldNotify(left: left, steps: steps, stale: false) { sent.append(left) }
            }
            precondition(sent == steps.sorted(by: >) + [0] && alerts.arrived)
        }
        var changed = TripAlerts()
        precondition(!changed.shouldNotify(left: 3, steps: [1], stale: false))
        precondition(changed.shouldNotify(left: 2, steps: [2], stale: false))
        precondition(!changed.shouldNotify(left: 1, steps: [2], stale: false))
        print("알림 시점 7가지·중복·통신 복구·설정 변경 확인 완료")
    }
}
