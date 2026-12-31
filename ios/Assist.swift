import Foundation

struct Guidance {
    var side = "", fast = "", exit = "", walk = "", floor = "", duration = ""
    var railTransfer = false
    var summary:String {
        [side.isEmpty ? "" : "내리는 문 "+side,fast.isEmpty ? "" : (railTransfer ? "빠른 환승 ":"빠른 하차 ")+fast,
         exit.isEmpty ? "" : exit+"번 출구",floor,duration,walk].filter{!$0.isEmpty}.joined(separator:" · ")
    }
    var speech:String {
        [exit.isEmpty ? "":exit+"번 출구로 나가세요.",floor,walk,duration].filter{!$0.isEmpty}.joined(separator:". ")
    }
    var payload:Record { ["doorSide":side, "fastTransfer":railTransfer ? fast:"","fastExit":railTransfer ? "":fast] }
}

actor Assist {
    static let shared = Assist()
    private let data:Record
    init() {
        if let url = Bundle.main.url(forResource:"AssistData",withExtension:"json"),
           let raw = try? Data(contentsOf:url),let dict = try? JSONSerialization.jsonObject(with:raw) as? Record { data = dict }
        else { data = [:] }
    }
    func detail(_ ride:Ride,_ next:Ride?) async -> Guidance {
        var g = Guidance()
        guard ride.rail,let b = ride.end,ride.stops.indices.contains(b) else { return g }
        func clean(_ s:String)->String {
            s.components(separatedBy:"(")[0].components(separatedBy:"방면")[0].replacingOccurrences(of:" ",with:"").replacingOccurrences(of:"역$",with:"",options:.regularExpression)
        }
        func name(_ i:Int)->String { ride.stops.indices.contains(i) ? clean(ride.stops[i].name):"" }
        func rows(_ key:String,_ fields:[String])->[[Any]] {
            (data[key] as? [[Any]] ?? []).filter { row in
                row.count>fields.count && fields.indices.allSatisfy { clean(str(row[$0])) == clean(fields[$0]) }
            }
        }
        let station = name(b),line = ride.label,after = name(b+1)
        let key = [line,station,name(b-1),after]
        g.side = rows("doors",key).first.map{str($0[4])} ?? ""
        if let next,next.rail,next.stops.indices.contains(next.board+1) {
            g.railTransfer = true
            let toward = clean(next.stops[next.board+1].name)
            let other = clean(next.stops[next.board].name)
            let transfer = key+[next.label,toward]
            if let positions = rows("transfers",transfer).first?[6] as? [String] { g.fast = positions.joined(separator:", ") }
            if let steps = rows("walks",transfer).first?[6] as? [String],
               !steps.contains(where:{$0.contains("엘리베이터") || $0.contains("승강기")}) { g.walk = steps.joined(separator:" → ") }
            let exact = rows("pairs",[station,line,after,other,next.label,toward]).filter{$0.count>=8}
            if let row = exact.min(by:{num($0[7]) < num($1[7])}) {
                g.fast = str(row[6])
                if num(row[7])>0 { g.duration = "환승 도보 \(max(1,Int((Double(num(row[7]))/60).rounded())))분" }
            }
            if g.fast.isEmpty {
                let options = rows("transfer",[line,station]).filter { $0.count>=6 && clean(str($0[3])) == clean(next.label) && clean(str($0[4])) == toward }
                let directional = options.filter { clean(str($0[2])) == clean(ride.stops.last!.name) }
                let doors = Set((directional.isEmpty ? options:directional).flatMap { $0[5] as? [String] ?? [] })
                if doors.count == 1 { g.fast = doors.first ?? "" }
            }
            let floors = Set(rows("platforms",[other,next.label+toward]).map{str($0[2])})
            if floors.count == 1,let floor = floors.first { g.floor = floor+" "+toward+" 방면 승차" }
            return g
        }
        if let next,!next.rail,next.board>=0 {
            let response = try? await request("api/kric-station",["action":"environs","line":line,"station":ride.stops[b].name])
            func normalize(_ x:String)->String { clean(x).replacingOccurrences(of:"[·.]|정류장$",with:"",options:.regularExpression) }
            let matches = (response?["rows"] as? [Record] ?? []).filter {
                str($0["busRoutNo"]).replacingOccurrences(of:"번",with:"") == next.label &&
                normalize(str($0["busStppNm"])) == normalize(next.stops[next.board].name)
            }
            let exits = Set(matches.map{str($0["exitNo"])}.filter{$0.range(of:"^[0-9]{1,2}(-[0-9]+)?$",options:.regularExpression) != nil})
            if exits.count == 1 { g.exit = exits.first ?? "" }
        }
        let response = try? await request("api/bus",["action":"fastExit","line":line,"station":ride.stops[b].name])
        var doors:[String] = []
        for item in response?["items"] as? [Record] ?? [] {
            let direction = clean(str(item["direction"])), facility = str(item["facility"]), door = str(item["door"])
            guard !direction.isEmpty,[after,name(ride.stops.count-1)].contains(direction),
                  facility.contains("계단") || facility.contains("에스컬레이터"),
                  door.range(of:"^[0-9]+-[0-9]+$",options:.regularExpression) != nil else { continue }
            if !g.exit.isEmpty && str(item["location"]).range(of:"(^|[^0-9])"+g.exit+"\\s*번?\\s*출구",options:.regularExpression) == nil { continue }
            if !doors.contains(door) { doors.append(door) }
        }
        if doors.isEmpty && g.exit.isEmpty { doors = rows("alight",[line,station,after.isEmpty ? station:after]).flatMap { $0[3] as? [String] ?? [] } }
        g.fast = doors.joined(separator:", ")
        return g
    }
}
