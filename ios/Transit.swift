
import UIKit
import SwiftUI

struct OriginalMap: UIViewRepresentable {
    let image:UIImage
    let points:[Int:CGPoint]
    let choose:(Int)->Void
    final class Zoom:NSObject,UIScrollViewDelegate {
        let canvas = UIImageView()
        var parent:OriginalMap
        init(_ value:OriginalMap) { parent = value }
        func viewForZooming(in scrollView:UIScrollView) -> UIView? { canvas }
        @objc func tap(_ recognizer:UITapGestureRecognizer) {
            let p = recognizer.location(in:canvas)
            func distance(_ q:CGPoint)->CGFloat { hypot(q.x-p.x,q.y-p.y) }
            guard let point = parent.points.min(by:{distance($0.value)<distance($1.value)}),
                  distance(point.value) * ((canvas.superview as? UIScrollView)?.zoomScale ?? 1) < 28 else { return }
            parent.choose(point.key)
        }
    }
    func makeCoordinator()->Zoom { Zoom(self) }
    func makeUIView(context:Context)->UIScrollView {
        let view = UIScrollView()
        let z = context.coordinator
        view.delegate = z; view.maximumZoomScale = 12
        z.canvas.image = image; z.canvas.frame = CGRect(origin:.zero,size:image.size)
        z.canvas.isUserInteractionEnabled = true
        z.canvas.addGestureRecognizer(UITapGestureRecognizer(target:z,action:#selector(Zoom.tap(_:))))
        view.addSubview(z.canvas); view.contentSize = image.size
        return view
    }
    func updateUIView(_ view:UIScrollView,context:Context) { context.coordinator.parent = self }
    func sizeThatFits(_ proposal:ProposedViewSize,uiView view:UIScrollView,context:Context)->CGSize? {
        guard let width = proposal.width,width > 0 else { return nil }
        let scale = min(width/image.size.width,360/image.size.height)
        if view.minimumZoomScale != scale {
            view.minimumZoomScale = scale; view.zoomScale = scale
        }
        return CGSize(width:width,height:min(360,image.size.height*scale*2))
    }
}
struct Atlas:View {
    let region:String
    let graph:Graph
    let choose:(Stop)->Void
    @State var photo:UIImage?
    @State var dots:[Int:CGPoint] = [:]
    @State var failed = false
    @State var retry = 0
    var body:some View {
        Group {
            if let photo { OriginalMap(image:photo,points:dots) { choose(graph.stops[$0]) }.frame(height:360) }
            else if failed { Button("노선도 다시 받기") { retry += 1 }.glassButtons() }
            else { ProgressView() }
        }.task(id:retry) {
            failed = false
            do {
                let maps:[String:(String,Double,Double,Double)] = [
                    "부산":("map-busan",0,3600,1103),"대구":("map-daegu",10000,3900,4096),
                    "대전":("map-daejeon",20000,3000,1400),"광주":("map-gwangju",30000,1848,1392)]
                let info = maps[region] ?? ("metro-official",0,1,1)
                let url = URL(string:"https://chltmddbsbus.vercel.app/"+info.0+".webp")!
                let (data,_) = try await URLSession.shared.data(from:url)
                guard let image = UIImage(data:data) else { throw URLError(.cannotDecodeContentData) }
                let raw = try await request(region == "수도권" ? "metro-official.json":"rail-data.json")
                let bounds = raw["bounds"] as? [Double] ?? [info.1,0,info.2,info.3]
                let offset = region == "수도권" ? 0:3
                var positions:[Int:CGPoint] = [:]
                for (i,row) in (raw["stations"] as? [Any] ?? []).enumerated() where graph.stops.indices.contains(i) {
                    guard let values = row as? [Any],values.count > offset+1,
                          let x = values[offset] as? Double,let y = values[offset+1] as? Double else { continue }
                    if offset == 3 && str(values.last) != region { continue }
                    let dx = (x-bounds[0])/bounds[2], dy = (y-bounds[1])/bounds[3]
                    guard (0...1).contains(dx),(0...1).contains(dy) else { continue }
                    positions[i] = CGPoint(x:dx*image.size.width,y:dy*image.size.height)
                }
                try Task.checkCancellation()
                dots = positions; photo = image
            } catch { failed = true }
        }
    }
}

extension Graph {
    func transit(_ a:Stop,_ b:Stop,mode:String) async throws -> [[Ride]] {
        let result = try await request("api/bus",["action":"transitPaths","mode":mode,"startX":String(a.lon),"startY":String(a.lat),"endX":String(b.lon),"endY":String(b.lat)])
        var answers:[[Ride]] = []
        var cache:[String:[Record]] = [:]
        for row in (result["items"] as? [Record] ?? []).prefix(12) {
            let steps = row["pathList"] as? [Record] ?? (row["pathList"] as? Record).map { [$0] } ?? []
            guard (1...5).contains(steps.count) else { continue }
            var rides:[Ride] = []
            for step in steps {
                try Task.checkCancellation()
                let id = str(step["routeId"]), name = str(step["routeNm"])
                let from = str(step["fid"]), to = str(step["tid"])
                if id.count == 9 && id.allSatisfy(\.isNumber) {
                    if cache[id] == nil {
                        let json = try? await request("api/bus",["action":"stations","cityCode":"SEOUL","routeId":id])
                        cache[id] = (json?["items"] as? [Record] ?? []).sorted { num($0["ord"]) < num($1["ord"]) }
                    }
                    let rows = cache[id] ?? []
                    var matches:[(Int,Int)] = []
                    for i in rows.indices where str(rows[i]["st_id"]) == from {
                        for j in rows.indices where j>i && str(rows[j]["st_id"]) == to { matches.append((i,j)) }
                    }
                    guard !from.isEmpty,!to.isEmpty,matches.count == 1,let (i,j) = matches.first else { break }
                    let stops = rows.map { Stop(id:num($0["ord"]),name:str($0["name"]),lat:Double(str($0["lat"])) ?? 0,lon:Double(str($0["lon"])) ?? 0) }
                    rides.append(Ride(label:name,color:"#386CDD",stops:stops,city:"SEOUL",route:id,board:i,end:j))
                } else {
                    let label = name.replacingOccurrences(of:"수도권 ",with:"")
                    guard let line = lines.first(where:{$0.name == label || $0.name == (Int(label).map { String($0)+"호선" } ?? "")}) else { break }
                    let f = str(step["fname"]),t = str(step["tname"])
                    var candidates:[Ride] = []
                    for p in line.paths {
                        let seq = p.map { stops[$0] }
                        guard let i = seq.firstIndex(where:{$0.name == f || $0.name+"역" == f}),
                              let j = seq.firstIndex(where:{$0.name == t || $0.name+"역" == t}),i != j else { continue }
                        candidates.append(Ride(label:line.name,color:line.color,stops:i<j ? seq:Array(seq.reversed()),board:i<j ? i:seq.count-1-i,end:i<j ? j:seq.count-1-j))
                    }
                    guard let ride = candidates.first else { break }
                    rides.append(ride)
                }
            }
            if rides.count == steps.count { answers.append(rides) }
        }
        return answers
    }
}
struct PlacePicker:View {
    @EnvironmentObject var model:Travel
    let graph:Graph
    let select:(Stop)->Void
    @State var query = ""
    @State var places:[Stop] = []
    @State var note = ""
    var body:some View {
        NavigationStack {
            List {
                if !note.isEmpty { Text(note) }
                ForEach(model.places.keys.sorted(),id:\.self) { key in
                    if let saved = model.places[key] { Button(key+" · "+saved.name) { select(saved) }.glassButtons() }
                }
                ForEach(places) { place in Button(place.name) { select(place) }.glassButtons() }
                ForEach(graph.stops.filter { query.isEmpty || $0.name.contains(query) }) { stop in
                    Button { select(stop) } label: {
                        VStack(alignment:.leading) {
                            Text(stop.name)
                            Text(graph.lines.filter { $0.paths.joined().contains(stop.id) }.map(\.name).joined(separator:" · ")).font(.caption)
                        }
                    }
                }
            }.navigationTitle("역·장소 선택").searchable(text:$query)
            .task(id:query) {
                note = ""; places = []
                guard query.count > 1 else { return }
                do {
                    try await Task.sleep(for:.milliseconds(400))
                    let result = try await request("api/bus",["action":"places","q":query])
                    try Task.checkCancellation()
                    places = (result["items"] as? [Record] ?? []).enumerated().compactMap { i,row in
                        guard let lat = row["lat"] as? Double,let lon = row["lon"] as? Double else { return nil }
                        return Stop(id: -1-i,name:str(row["name"])+" "+str(row["area"]),lat:lat,lon:lon)
                    }
                } catch { if !Task.isCancelled { note = "장소 검색 연결 실패" } }
            }
        }
    }
}
struct Plan:View {
    @EnvironmentObject var m:Travel
    @State var picking:Int?
    @State var mode = "rail"
    @State var places:[Int:Stop] = [:]
    @State var results:[[Ride]] = []
    @State var note = ""
    @State var job:Task<Void,Never>?
    let titles = ["출발","경유","도착"]
    func point(_ i:Int)->Stop? { m.points[i].map { m.graph.stops[$0] } ?? places[i] }
    func reset() { job?.cancel(); results = []; note = "" }
    func search() {
        reset()
        let points = (0..<3).compactMap(point)
        note = "경로 조회 중"
        job = Task { @MainActor in
            do {
                var choices:[[Ride]] = [[]]
                for (a,b) in zip(points,points.dropFirst()) {
                    let options:[[Ride]]
                    if mode == "rail" {
                        guard a.id >= 0,b.id >= 0 else { note = "장소는 버스 또는 혼합을 선택해 주세요"; return }
                        options = [m.graph.path(a.id,b.id)]
                    } else { let seoul = (try? await m.graph.transit(a,b,mode:mode)) ?? []
                        if seoul.isEmpty {
                            note = "지역 노선과 환승 지점을 확인하고 있어요"
                            options = try await BusNetwork.shared.find(a,b,m.graph,mixed:mode == "mixed")
                        } else { options = seoul } }
                    try Task.checkCancellation()
                    var next:[[Ride]] = []
                    for prefix in choices {
                        for route in options where !route.isEmpty && prefix.count+route.count <= 5 { next.append(prefix+route) }
                    }
                    choices = Array(next.prefix(12))
                }
                results = choices.map { trip in trip.map { r in var copy = r; copy.id = UUID(); return copy } }
                note = choices.isEmpty ? "안내 가능한 경로가 없어요":""
            } catch { if !Task.isCancelled { note = "경로 조회 실패" } }
        }
    }
    var body:some View {
        NavigationStack {
            List {
                GlassSegments(title:"교통수단",selection:$mode,options:[("지하철","rail"),("버스","bus"),("혼합","mixed")])
                if mode != "rail" { Text("환승 최대 4회 · 도보 경로 확인 후 거리 표시").font(.caption) }
                ForEach(0..<3,id:\.self) { i in
                    Button { picking = i } label: {
                        HStack { Text(titles[i]); Spacer(); Text(point(i)?.name ?? "역·장소 선택") }
                    }.glassButtons()
                }
                HStack {
                    Button("반대로") {
                        let first = places[0]; places[0] = places[2]; places[2] = first
                        m.points.swapAt(0,2); reset()
                    }
                    Button("경유 삭제") { m.points[1] = nil; places[1] = nil; reset() }
                    Button("경로 찾기") { search() }.disabled(point(0) == nil || point(2) == nil)
                }.glassButtons()
                if !note.isEmpty { Text(note) }
                ForEach(results.indices,id:\.self) { i in
                    Section("경로 \(i+1) · 환승 \(results[i].count-1)회") {
                        if let a = point(0),let b = point(2),point(1) == nil {
                            WalkSummary(rides:results[i],from:a,to:b).id(results[i].first?.id)
                        }
                        ForEach(results[i]) { ride in
                            VStack(alignment:.leading) {
                                Text(ride.label).bold().foregroundStyle(Color(hex:ride.color))
                                Text(ride.stops[ride.board].name+" → "+ride.stops[ride.end!].name)
                                LegHints(ride:ride,legs:results[i])
                            }
                        }
                        Button("안내 시작") { m.start(results[i][0],legs:Array(results[i].dropFirst())) }.glassButtons()
                    }
                }
            }.navigationTitle("길찾기").toolbar(.hidden,for:.navigationBar)
            .onChange(of:m.points) { _,_ in reset() }
            .onChange(of:mode) { _,_ in reset() }
            .sheet(isPresented:Binding(get:{picking != nil},set:{if !$0 { picking = nil }})) {
                PlacePicker(graph:m.graph) { stop in
                    guard let i = picking else { return }
                    places[i] = stop.id < 0 ? stop:nil
                    m.points[i] = stop.id < 0 ? nil:stop.id
                    if stop.id < 0 && mode == "rail" { mode = "mixed" }
                    picking = nil; reset()
                }
            }
        }
    }
}

struct LegHints:View {
    let ride:Ride
    let legs:[Ride]
    @State private var info = Guidance()
    var body:some View {
        Text(info.summary).font(.caption).foregroundStyle(.secondary).task(id:ride.id) {
            guard let i = legs.firstIndex(where:{$0.id == ride.id}) else { return }
            info = await Assist.shared.detail(ride,legs.indices.contains(i+1) ? legs[i+1]:nil)
        }
    }
}

struct PlacesSettings:View {
    @EnvironmentObject var model:Travel
    @State var label = ""
    @State var choosing = false
    var body:some View {
        Section("내 장소") {
            ForEach(model.places.keys.sorted(),id:\.self) { key in
                if let place = model.places[key] {
                    Text(key+" · "+place.name).swipeActions {
                        Button("삭제",role:.destructive) { model.places[key] = nil }.glassButtons()
                    }
                }
            }
            TextField("집, 회사 등 이름",text:$label)
            Button("장소 선택") { choosing = true }.glassButtons().disabled(label.trimmingCharacters(in:.whitespaces).isEmpty)
        }.sheet(isPresented:$choosing) {
            PlacePicker(graph:model.graph) { stop in
                model.places[label.trimmingCharacters(in:.whitespaces)] = stop
                label = ""; choosing = false
            }
        }
    }
}
