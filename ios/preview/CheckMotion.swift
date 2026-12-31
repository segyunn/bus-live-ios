import Foundation
@main struct CheckMotion {
    static func main() {
        var ride = MotionRide()
        for t in 1...15 { precondition(!ride.sample(0.2,0,0.2,Double(t))) }
        for t in 16...25 { _ = ride.sample(0.11,0,0.02,Double(t)) }
        precondition(ride.moving)
        for t in 26...69 { _ = ride.sample(0,0,0.01,Double(t)) }
        precondition(ride.position == 0)
        for t in 70...79 { _ = ride.sample(-0.11,0,0.02,Double(t)) }
        for t in 80...95 { _ = ride.sample(0,0,0.01,Double(t)) }
        precondition(!ride.moving && ride.position == 1)
    }
}
