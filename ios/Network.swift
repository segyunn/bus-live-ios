import Foundation

private func metres(_ a:Stop,_ b:Stop)->Double {
    hypot((a.lat-b.lat)*111200,(a.lon-b.lon)*89000)
}

actor BusNetwork {
    static let shared = BusNetwork()
    private var cache:[String:([Ride],Date)] = [:]
    private func city(_ code:String) async throws -> [Ride] {
        if let hit = cache[code],Date().timeIntervalSince(hit.1)<43200 { return hit.0 }
        let file = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("routes-"+code+".json")
        let date = (try? file.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let old = (try? JSONDecoder().decode([Ride].self,from:Data(contentsOf:file))) ?? []
        if !old.isEmpty && Date().timeIntervalSince(date)<43200 { cache[code]=(old,date); return old }
        var routes:[Ride] = []
        if code == "SEOUL" {
            let source = try await request("seoul-routes.json")
            let overlay = try? await request("seoul-master-overlay.json")
            var stops = source["stops"] as? Record ?? [:]
            stops.merge(overlay?["stops"] as? Record ?? [:]) { _,b in b }
            let changes = overlay?["routes"] as? Record ?? [:]
            for row in source["routes"] as? [[Any]] ?? [] where row.count>=5 {
                let id = str(row[0])
                let seq = (changes[id] ?? row[4]) as? [[Any]] ?? []
                let path:[Stop] = seq.compactMap { item in
                    guard item.count>=2,let s = stops[str(item[1])] as? [Any],s.count>=3,
                          let lat = Double(str(s[1])),let lon = Double(str(s[2])) else { return nil }
                    return Stop(id:num(item[0]),name:str(s[0]),lat:lat,lon:lon)
                }
                if path.count>1 { routes.append(Ride(label:str(row[1]),color:"#386CDD",stops:path,city:code,route:id,board:0)) }
            }
        } else {
            let json = try await request("api/bus",["action":"routes","cityCode":code])
            let list = (json["items"] as? [Record] ?? []).map { (str($0["id"]),str($0["raw_no"])) }
            var failed = 0
            for i in stride(from:0,to:list.count,by:4) {
                try Task.checkCancellation()
                let batch = list[i..<min(i+4,list.count)]
                await withTaskGroup(of:Ride?.self) { group in
                    for (id,label) in batch {
                        group.addTask {
                            guard let json = try? await request("api/bus",["action":"stations","cityCode":code,"routeId":id]) else { return nil }
                            let path:[Stop] = (json["items"] as? [Record] ?? []).compactMap { row in
                                guard let lat = Double(str(row["lat"])),let lon = Double(str(row["lon"])),lat>0,lon>0 else { return nil }
                                return Stop(id:num(row["ord"]),name:str(row["name"]),lat:lat,lon:lon)
                            }.sorted { $0.id < $1.id }
                            return path.count>1 ? Ride(label:label,color:"#386CDD",stops:path,city:code,route:id,board:0):nil
                        }
                    }
                    for await ride in group {
                        if let ride { routes.append(ride) } else { failed += 1 }
                    }
                }
                if failed>=12 && routes.isEmpty { break }
            }
            if failed>0 {
                let fresh = Set(routes.map(\.route))
                routes += old.filter { !fresh.contains($0.route) }
            }
        }
        try Task.checkCancellation()
        guard !routes.isEmpty else { return old }
        cache[code]=(routes,Date())
        try? JSONEncoder().encode(routes).write(to:file,options:.atomic)
        return routes
    }
    func find(_ from:Stop,_ to:Stop,_ graph:Graph,mixed:Bool) async throws -> [[Ride]] {
        var codes:[String] = []
        let mid = Stop(id:-1,name:"",lat:(from.lat+to.lat)/2,lon:(from.lon+to.lon)/2)
        var lists:[[String]] = []
        for p in [from,to,mid] {
            let json = try? await request("api/bus",["action":"nearStops","lat":String(p.lat),"lon":String(p.lon)])
            let names = (json?["items"] as? [Record] ?? []).map { str($0["city"]) }
            let counts = Dictionary(grouping:names,by:{$0})
            lists.append(counts.keys.sorted { counts[$0]!.count > counts[$1]!.count })
        }
        for i in 0..<4 {
            for list in lists where list.indices.contains(i) {
                let code = list[i] == "11" ? "SEOUL":list[i]
                if !codes.contains(code) && !code.isEmpty && (code == "SEOUL" || code.allSatisfy(\.isNumber)) { codes.append(code) }
            }
        }
        var network:[Ride] = []
        for code in codes.prefix(4) {
            try Task.checkCancellation()
            if let found = try? await city(code) { network += found }
        }
        if mixed {
            for line in graph.lines {
                for (pi,path) in line.paths.enumerated() {
                    let circle = line.name == "2호선" && pi == 0
                    let stops = (circle ? path+path:path).map { graph.stops[$0] }
                    for (dir,seq) in [stops,Array(stops.reversed())].enumerated() {
                        network.append(Ride(label:line.name,color:line.color,stops:seq,direction:circle ? dir:nil,board:0))
                    }
                }
            }
        }
        return try JourneySearch(routes:network).paths(from,to)
    }
}

struct JourneySearch {
    let routes:[Ride]
    struct Visit {
        let cost:Double
        let legs:[Ride]
    }
    struct Cell:Hashable { let x,y:Int }
    struct Position:Hashable { let line,index:Int }
    func paths(_ from:Stop,_ to:Stop) throws -> [[Ride]] {
        var grid:[Cell:[Position]] = [:]
        func cell(_ s:Stop)->Cell { Cell(x:Int(s.lon*100),y:Int(s.lat*100)) }
        for (l,r) in routes.enumerated() {
            for (i,s) in r.stops.enumerated() { grid[cell(s),default:[]].append(Position(line:l,index:i)) }
        }
        var best:[Position:Double] = [:], ready:[Int:[Int:Visit]] = [:]
        func connect(_ p:Stop,_ trip:Visit,_ limit:Double) {
            let c = cell(p)
            for x in c.x-1...c.x+1 {
                for y in c.y-1...c.y+1 {
                    for pos in grid[Cell(x:x,y:y)] ?? [] {
                        let r = routes[pos.line]
                        if trip.legs.last?.id == r.id { continue }
                        let walk = metres(p,r.stops[pos.index])
                        let cost = trip.cost+walk/72+(r.rail ? 3:5)
                        if walk>limit || cost >= (best[pos] ?? .infinity) { continue }
                        best[pos]=cost
                        ready[pos.line,default:[:]][pos.index]=Visit(cost:cost,legs:trip.legs)
                    }
                }
            }
        }
        connect(from,Visit(cost:0,legs:[]),750)
        var results:[Visit] = [], reached:[Position:Double] = [:]
        for depth in 1...5 {
            let batch = ready; ready.removeAll()
            for (l,entries) in batch {
                try Task.checkCancellation()
                let route = routes[l]
                var active:Visit?, board = 0
                for (i,stop) in route.stops.enumerated() {
                    if let previous = active {
                        let cost = previous.cost + (route.rail ? 2:max(0.65,metres(route.stops[i-1],stop)/340))
                        active = Visit(cost:cost,legs:previous.legs)
                        let pos = Position(line:l,index:i)
                        if cost < (reached[pos] ?? .infinity) {
                            reached[pos]=cost
                            var ride = route; ride.board = board; ride.end = i
                            let legs = previous.legs+[ride], walk = metres(stop,to)
                            if walk<=750 { results.append(Visit(cost:cost+walk/72,legs:legs)) }
                            if depth<5 && cost<120 { connect(stop,Visit(cost:cost,legs:legs),300) }
                        }
                    }
                    if let entry = entries[i],entry.cost < (active?.cost ?? .infinity) { active = entry; board = i }
                }
            }
            if ready.isEmpty { break }
        }
        var keys = Set<String>()
        return results.sorted { $0.cost < $1.cost }.filter { v in
            keys.insert(v.legs.map { $0.city+$0.route+$0.label }.joined(separator:"|")).inserted
        }.prefix(12).map(\.legs)
    }
}
