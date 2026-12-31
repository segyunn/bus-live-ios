import Foundation
struct MotionRide {
    var sx = 0.0, sy = 0.0, px = 0.0, py = 0.0
    var count = 0, quiet = 0, position = 0
    var used = false, moving = false
    var last = 0.0, departure = 0.0, brake = 0.0, event = 0.0
    mutating func clear() {
        px = 0; py = 0; count = 0; used = false
    }
    mutating func sample(_ x:Double,_ y:Double,_ noise:Double,_ t:Double) -> Bool {
        if t-last > 5 || noise > 0.12 {
            clear(); sx = 0; sy = 0; quiet = 0
            if t-last > 5 { brake = 0 }
        }
        last = t
        guard noise <= 0.12 else { return false }
        sx = (sx+x)/2; sy = (sy+y)/2
        if hypot(sx,sy) > 0.03 {
            if count > 0 && px*sx+py*sy <= 0 { clear() }
            px += x; py += y; count += 1; quiet = 0
            guard !used, count >= 6, hypot(px,py) >= 0.6 else { return false }
            used = true
            if moving { brake = t; return false }
            moving = true; departure = t; brake = 0; event = t
            return true
        }
        clear(); quiet = noise < 0.015 ? quiet+1 : 0
        if moving && brake > 0 && t-brake <= 40 && quiet >= 5 && t-departure >= 45 {
            position += 1; moving = false; brake = 0; event = t
            return true
        }
        return false
    }
}

