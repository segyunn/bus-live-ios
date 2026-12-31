import SwiftUI
import MapKit
import CoreLocation

typealias Record = [String:Any]
func str(_ x: Any?) -> String { x.map { String(describing:$0) } ?? "" }
func num(_ x: Any?) -> Int { Int(str(x)) ?? 0 }
struct Stop: Codable, Hashable, Identifiable {
    var id:Int
    var name:String
    var lat:Double
    var lon:Double
    var point:CLLocationCoordinate2D { .init(latitude:lat, longitude:lon) }
}
struct Line: Codable {
    var name,color:String
    var paths:[[Int]]
}
struct Ride: Codable, Identifiable {
    var id = UUID()
    var label:String
    var color:String
    var stops:[Stop]
    var city = ""
    var route = ""
    var vehicle = ""
    var times:[Int] = []
    var service = ""
    var serviceDay = ""
    var board:Int
    var end:Int?
    var waiting = true
    var rail:Bool { city.isEmpty }
    var target:Int { waiting ? board : end ?? board }
}
struct Graph {
    var stops:[Stop] = []
    var lines:[Line] = []
    func path(_ start:Int,_ end:Int) -> [Ride] {
        if start == end { return [] }
        var edges:[Int:[(Int,Int)]] = [:]
        for (l,line) in lines.enumerated() {
            for p in line.paths {
                for (a,b) in zip(p,p.dropFirst()) {
                    edges[a,default:[]].append((b,l))
                    edges[b,default:[]].append((a,l))
                }
            }
        }
        var queue = [start], seen:Set<Int> = [start], prev:[Int:(Int,Int)] = [:], i = 0
        while i < queue.count && !seen.contains(end) {
            let a = queue[i]; i += 1
            for (b,l) in edges[a] ?? [] where seen.insert(b).inserted {
                queue.append(b); prev[b] = (a,l)
            }
        }
        var result:[Ride] = [], b = end
        while let (a,l) = prev[b] {
            let line = lines[l]
            if result.first?.label == line.name {
                result[0].stops.insert(stops[a],at:0)
                result[0].end = result[0].stops.count-1
            } else {
                result.insert(Ride(label:line.name,color:line.color,stops:[stops[a],stops[b]],board:0,end:1),at:0)
            }
            b = a
        }
        return result.map { leg in
            guard let line = lines.first(where:{$0.name == leg.label}) else { return leg }
            for path in line.paths {
                for ids in [path,Array(path.reversed())] {
                    guard let i = ids.firstIndex(of:leg.stops[0].id),ids.dropFirst(i).starts(with:leg.stops.map(\.id)) else { continue }
                    return Ride(label:leg.label,color:leg.color,stops:ids.map{stops[$0]},board:i,end:i+leg.stops.count-1)
                }
            }
            return leg
        }
    }
}
func request(_ path:String, _ query:[String:String] = [:]) async throws -> Record {
    var url = URLComponents(string:"https://chltmddbsbus.vercel.app/"+path)!
    if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name:$0.key,value:$0.value) } }
    let (data,response) = try await URLSession.shared.data(from:url.url!)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let json = try JSONSerialization.jsonObject(with:data) as? Record,
          json["error"] == nil else { throw URLError(.badServerResponse) }
    return json
}
func minute() -> Int {
    var calendar = Calendar(identifier:.gregorian)
    calendar.timeZone = TimeZone(identifier:"Asia/Seoul")!
    let now = Date()
    let h = calendar.component(.hour,from:now)
    return (h < 3 ? h+24 : h)*60 + calendar.component(.minute,from:now)
}
@MainActor final class Travel: ObservableObject {
    let engine = Bridge()
    @Published var places:[String:Stop] = (try? JSONDecoder().decode([String:Stop].self,from:UserDefaults.standard.data(forKey:"places.v1") ?? Data())) ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(places),forKey:"places.v1") }
    }
    @Published var graph = Graph()
    @Published var tab = 0
    @Published var guidance = Guidance()
    private var guidanceJob:Task<Void,Never>?
    func updateGuidance() {
        guidanceJob?.cancel()
        guidance = Guidance()
        guard let ride = trip,ride.rail,let end = ride.end else { return }
        let next = remaining.first
        guidanceJob = Task {
            let info = await Assist.shared.detail(ride,next)
            guard !Task.isCancelled,trip?.id == ride.id,trip?.end == end else { return }
            guidance = info
            var payload = info.payload
            payload["guidanceTarget"] = ride.stops[end].name
            payload["guidanceUpdate"] = true
            payload["rail"] = true
            payload["boarding"] = ride.waiting
            payload["sound"] = sound
            engine.receive(payload)
        }
    }
    @Published var trip:Ride?
    @Published var remaining:[Ride] = []
    @Published var current:Int?
    @Published var status = ""
    @Published var choosing = false
    @Published var points:[Int?] = [nil,nil,nil]
    @Published var saved:[Ride] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved),forKey:"native.saved") }
    }
    private var motion = MotionRide()
    private var lastRefresh = Date.distantPast
    init() {
        engine.onMotion = { [weak self] x,y,noise in
            guard let self,let r = self.trip,!r.waiting,!r.times.isEmpty else { return }
            let now = Date().timeIntervalSince1970
            guard self.motion.sample(x,y,noise,now) else { return }
            self.motion.position = min(self.motion.position,r.target)
            self.lastRefresh = .distantPast
            Task { await self.refresh() }
        }
        engine.onFix = { [weak self] in Task { @MainActor in await self?.refresh() } }
        saved = (try? JSONDecoder().decode([Ride].self,from:UserDefaults.standard.data(forKey:"native.saved") ?? Data())) ?? []
    }
    func load() async {
        do {
            let raw = try await request("rail-data.json")
            let lines = try JSONDecoder().decode([Line].self,from:JSONSerialization.data(withJSONObject:raw["lines"] ?? []))
            let stops = (raw["stations"] as? [[Any]] ?? []).enumerated().map { i,r in
                Stop(id:i,name:str(r[0]).components(separatedBy:"|").dropFirst().first ?? str(r[0]),lat:r[1] as? Double ?? 0,lon:r[2] as? Double ?? 0)
            }
            guard !stops.isEmpty, lines.allSatisfy({ $0.paths.joined().allSatisfy(stops.indices.contains) }) else { throw URLError(.cannotParseResponse) }
            graph = Graph(stops:stops,lines:lines)
        } catch { status = "노선도 연결 실패" }
    }
    func start(_ r:Ride, legs:[Ride] = []) {
        engine.receive(["stop":true])
        remaining = legs
        var ride = r; ride.id = UUID()
        lastRefresh = .distantPast; current = nil; status = "위치 확인 중"
        trip = ride
        motion = MotionRide(); motion.position = max(0,ride.board)
        engine.receive(["motion":ride.rail && !ride.waiting && !ride.times.isEmpty])
        engine.receive(["trackingActive":ride.vehicle == "GPS" || !UserDefaults.standard.bool(forKey:"hideLive")])
        if ride.vehicle == "GPS" { engine.receive(["gpsTracking":true]) }
        engine.receive(["alarmStart":true,"boarding":ride.waiting,"sound":sound])
        updateGuidance()
        choosing = ride.end == nil && ride.board+1 < ride.stops.count
    }
    var sound:Bool { !UserDefaults.standard.bool(forKey:"mute") }
    func stop() {
        guidanceJob?.cancel(); guidance = Guidance()
        choosing = false; trip = nil; remaining = []; current = nil; status = ""
        engine.receive(["stop":true])
    }
    func correct(_ i:Int) {
        motion = MotionRide(); motion.position = i; motion.event = Date().timeIntervalSince1970
        lastRefresh = .distantPast
        Task { await refresh() }
    }
    func boarded() {
        guard var r = trip else { return }
        if r.end == nil { choosing = true; return }
        r.waiting = false; start(r,legs:remaining)
    }
    func refresh() async {
        guard var r = trip else { return }
        guard Date().timeIntervalSince(lastRefresh) >= 4 else { return }
        lastRefresh = Date()
        var index:Int?, moving = false, timestamp = Date().timeIntervalSince1970*1000
        do {
            if r.rail && r.waiting && r.times.isEmpty && r.vehicle.isEmpty,
               let line = graph.lines.firstIndex(where:{$0.name == r.label}),line >= 19 || line == 16,
               let end = r.end {
                var calendar = Calendar(identifier:.gregorian)
                calendar.timeZone = TimeZone(identifier:"Asia/Seoul")!
                let w = calendar.component(.weekday,from:Date())
                let day = w == 1 ? 2:w == 7 ? 1:0
                let options = try await departures(line,r.stops[r.board],day,day)
                guard trip?.id == r.id else { return }
                for var candidate in options where !candidate.service.isEmpty {
                    if let j = candidate.stops.firstIndex(where:{$0.id == r.stops[end].id}),j > candidate.board {
                        candidate.end = j; start(candidate,legs:remaining); return
                    }
                }
                status = "목적지까지 가는 열차 없음"; return
            }
            if !r.times.isEmpty {
                let m = minute()
                if !r.waiting && !r.serviceDay.isEmpty {
                    guard !r.service.isEmpty else { status = "열차번호가 없어 하차 시각 확인 불가"; return }
                    if r.times.count == 1 {
                        let target = r.target
                        let info = try await request("api/kric-timetable",["line":r.label,"station":r.stops[target].name,"day":r.serviceDay,"v":"2"])
                        guard trip?.id == r.id,trip?.target == target else { return }
                        guard let row = (info["rows"] as? [Record])?.first(where:{str($0["trainNo"]) == r.service}) else { status = "하차 시각 확인 불가"; return }
                        let digits = str(row["arrive"]).filter(\.isNumber)
                        guard digits.count >= 4,let h = Int(digits.prefix(2)),let mm = Int(digits.dropFirst(2).prefix(2)) else { status = "하차 시각 확인 불가"; return }
                        let arrival = (h < 3 ? h+24:h)*60+mm
                        guard arrival > r.times[0] else { status = "시각표 확인 필요"; return }
                        let base = r.times[0]
                        r.times = (0...target).map { base + (arrival-base)*$0/target }
                        trip?.times = r.times
                    }
                }
                index = r.times.lastIndex(where:{$0 <= m})
                if !r.waiting {
                    if motion.event > 0 && Date().timeIntervalSince1970-motion.event < 240 {
                        index = motion.position; moving = motion.moving
                    } else if let predicted = index {
                        motion.position = predicted
                    }
                }
                if index == nil { status = "출발 대기"; return }
            } else if r.vehicle == "GPS" && !r.rail && !r.waiting {
                guard let fix = engine.latestFix,fix.horizontalAccuracy <= 65,abs(fix.timestamp.timeIntervalSinceNow)<20 else { status = "GPS 확인 중"; return }
                let lower = max(0,current ?? r.board)
                guard lower <= r.target else { return }
                let high = current == nil ? r.target:min(r.target,lower+4)
                func distance(_ i:Int)->Double {
                    let stop = r.stops[i]
                    return fix.distance(from:CLLocation(latitude:stop.lat,longitude:stop.lon))
                }
                guard let nearest = (lower...high).min(by:{distance($0)<distance($1)}),
                      distance(nearest) <= (nearest == r.target ? 45:150) else { status = "GPS로 경로 확인 중"; return }
                index = nearest
                timestamp = fix.timestamp.timeIntervalSince1970*1000
            } else {
                let json = try await (r.rail ? request("api/metro",["line":r.label]) :
                    request("api/bus",["action":"buspos","cityCode":r.city,"routeId":r.route]))
                guard trip?.id == r.id else { return }
                let rows = json[r.rail ? "rows":"items"] as? [Record] ?? []
                var best = Int.max
                let pinned = r.vehicle
                for row in rows {
                    let vehicle = str(row[r.rail ? "no":"veh_no"])
                    if vehicle.isEmpty || (!pinned.isEmpty && pinned != vehicle) { continue }
                    let pos = r.rail ? r.stops.firstIndex(where:{$0.name == str(row["station"])}) : r.stops.firstIndex(where:{$0.id == num(row["ord"])})
                    guard let p = pos, p <= r.target, r.target-p < best else { continue }
                    if r.rail && pinned.isEmpty {
                        let goal = r.waiting ? (r.end ?? r.target):r.target
                        if !r.stops.dropFirst(goal).contains(where:{$0.name == str(row["end"])}) { continue }
                    }
                    best = r.target-p; index = p; r.vehicle = vehicle
                    moving = r.rail ? num(row["status"]) == 2 : row["in_transit"] as? Bool == true
                    timestamp = (row["at"] ?? json["at"]) as? Double ?? timestamp
                }
            }
            guard let i = index, Date().timeIntervalSince1970*1000-timestamp < Trip.freshSeconds(r.rail)*1000 else { status = "위치 갱신 대기"; return }
            guard trip?.id == r.id,trip?.target == r.target else { return }
            current = i; trip?.vehicle = r.vehicle
            let left = max(0,r.target-i)
            status = r.stops[i].name + (r.times.isEmpty ? (moving ? " 출발":" 부근"):(moving ? " · 출발 감지":motion.event > 0 && Date().timeIntervalSince1970-motion.event < 240 ? " · 센서 추정":" · 시간표 예상"))
            let start = max(0,min(i-1,r.stops.count-6))
            let nodes:[RouteDiagram.Node] = (start..<min(start+6,r.stops.count)).map { j in
                RouteDiagram.Node(name:r.stops[j].name,style:j == r.target ? "bold":"",dot:j == r.target ? "target":"stop",mark:"",chevron:i == j ? "pos-chevron-dot":"",left:j>0,right:j+1<r.stops.count,gap:false,count:"",passed:j<i)
            }
            var diagram = RouteDiagram(nodes:nodes,bubble:r.vehicle,crowd:"",crowdColor:"",ratio:0.5,passed:Double(i-start)/Double(max(1,nodes.count-1)),main:r.color,line:r.color)
            diagram.guidance = guidance.summary
            diagram.boarding = r.waiting
            let encoded = try JSONEncoder().encode(diagram)
            let transfer = guidance.speech + " " + (remaining.first.map { next in
                next.stops[next.board].name + "에서 " + next.label + (next.rail ? " " + next.stops[min(next.board+1,next.stops.count-1)].name + " 방면":"번 버스") + "으로 환승하세요."
            } ?? "")
            var payload:Record = ["continues":r.waiting ? r.end != nil : !remaining.isEmpty,"transferNotice":transfer,"key":r.id.uuidString,"number":r.label,"endpoints":r.stops.first!.name+" – "+r.stops.last!.name,
                "left":left,"diagram":String(decoding:encoded,as:UTF8.self),"rail":r.rail,"target":r.stops[r.target].name,
                "boarding":r.waiting,"checkedAt":timestamp,"status":status,"moving":moving,"sound":sound,
                "live": !UserDefaults.standard.bool(forKey:"hideLive"),"alertSteps":(1...3).filter { !UserDefaults.standard.bool(forKey:"off\($0)") }]
            payload.merge(guidance.payload) { _,new in new }
            if let end = r.end { payload["guidanceTarget"] = r.stops[end].name }
            let notice = transfer.trimmingCharacters(in:.whitespaces)
            payload["transferNotice"] = notice
            if !r.waiting && left == 0 && !notice.isEmpty {
                payload["arrivalBody"] = r.stops[r.target].name+(r.rail ? " 역":" 정류장")+"에 도착했습니다. "+notice
                payload["notificationBody"] = notice
            }
            engine.receive(payload)
            if left == 0 && !moving && !choosing {
                if r.waiting && r.end != nil { engine.receive(["boarded":true,"sound":sound]); boarded() }
                else if let next = remaining.first { start(next,legs:Array(remaining.dropFirst())) }
                else { stop() }
            }
        } catch { if trip?.id == r.id { status = "갱신 지연" } }
    }
}

extension View {
    @ViewBuilder func glassButtons() -> some View {
        if #available(iOS 26,*) { self.buttonStyle(.glass) }
        else { self.buttonStyle(.bordered) }
    }
}
struct NativeHome:View {
    @StateObject var model = Travel()
    @AppStorage("audioMode") var audio = "bluetooth"
    @AppStorage("voice") var voice = "yuna"
    var body:some View {
        TabView(selection:$model.tab) {
            Plan().tabItem { Label("길찾기",systemImage:"arrow.triangle.turn.up.right.circle") }.tag(0)
            Buses(board:true).tabItem { Label("승차 알림",systemImage:"bus.fill") }.tag(1)
            Buses(board:false).tabItem { Label("하차 알림",systemImage:"stop.circle") }.tag(2)
            Subway().tabItem { Label("지하철",systemImage:"tram.fill") }.tag(3)
            Preferences().tabItem { Label("설정",systemImage:"gearshape") }.tag(4)
        }
        .tint(.teal)
        .fullScreenCover(isPresented:Binding(get:{ model.trip != nil },set:{ if !$0 { model.stop() } })) {
            ActiveRide()
        }
        .environmentObject(model)
        .task { await model.load() }
        .task(id:audio) { model.engine.receive(["audioOutput":audio]) }
        .task(id:voice) { model.engine.receive(["voicePick":voice]) }
        .task(id:model.trip?.id) {
            while model.trip != nil && !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for:.seconds(5))
            }
        }
    }
}
struct Preferences:View {
    @EnvironmentObject var m:Travel
    @AppStorage("audioMode") var audio = "bluetooth"
    @AppStorage("voice") var voice = "yuna"
    @AppStorage("mute") var mute = false
    @AppStorage("hideLive") var hide = false
    var body:some View {
        NavigationStack {
            Form {
                Section("알림") {
                    Toggle("음성 안내 끄기",isOn:$mute)
                    Toggle("실시간 현황 끄기",isOn:$hide)
                    Picker("출력",selection:$audio) {
                        Text("블루투스 연결 시만").tag("bluetooth")
                        Text("항상").tag("always")
                    }
                    Picker("목소리",selection:$voice) {
                        Text("유나").tag("yuna"); Text("소라").tag("sora"); Text("Siri").tag("siri")
                    }
                    Button("미리 듣기") { m.engine.receive(["voicePreview":true]) }.glassButtons()
                    ForEach(1...3,id:\.self) { step in StepSetting(step:step) }
                }
                PlacesSettings()
                Section("즐겨찾기") {
                    ForEach(m.saved) { ride in
                        Button(ride.label+" · "+ride.stops[max(0,ride.board)].name) { m.start(ride) }
                    }.onDelete { m.saved.remove(atOffsets:$0) }
                }
                Text("LivBus "+str(Bundle.main.infoDictionary?["CFBundleShortVersionString"]))
            }.navigationTitle("설정")
        }
    }
}
struct StepSetting:View {
    let step:Int
    @State var enabled = true
    var body:some View {
        Toggle("\(step)전",isOn:$enabled)
            .onAppear { enabled = !UserDefaults.standard.bool(forKey:"off\(step)") }
            .onChange(of:enabled) { _,v in UserDefaults.standard.set(!v,forKey:"off\(step)") }
    }
}
struct ActiveRide:View {
    @EnvironmentObject var m:Travel
    @State var map = false
    var body:some View {
        NavigationStack {
            if let r = m.trip {
                List {
                    Section {
                        Text(r.label).font(.largeTitle.bold()).foregroundStyle(Color(hex:r.color))
                        Text(r.stops[r.target].name + (r.waiting ? " 승차":" 하차")).font(.title2.bold())
                        if let i = m.current { Text("\(max(0,r.target-i))개 전").font(.title.bold()).monospacedDigit() }
                        Text(m.status)
                        if !m.guidance.summary.isEmpty { Text(m.guidance.summary).font(.subheadline).foregroundStyle(.secondary) }
                        if r.rail && !r.waiting && !r.times.isEmpty {
                            Menu("위치 수정") {
                                ForEach(max(0,r.board)..<r.target,id:\.self) { i in
                                    Button(r.stops[i].name) { m.correct(i) }
                                }
                            }
                        }
                        ForEach(m.remaining) { next in
                            Text("환승 · "+next.label+" "+next.stops[next.board].name+" 승차")
                        }
                        HStack {
                            Button("하차 위치") { m.choosing = true }
                            if r.waiting { Button("탑승 완료") { m.boarded() } }
                            Button("저장",systemImage:"star") {
                                var saved = r; saved.vehicle = ""; saved.times = []; saved.serviceDay = ""; saved.service = ""
                                m.saved.removeAll { $0.id == saved.id }; m.saved.append(saved)
                            }.labelStyle(.iconOnly)
                        }.glassButtons()
                        DisclosureGroup("지도",isExpanded:$map) {
                            if map { RouteMap(stops:r.stops,selected:r.stops[r.target].id).frame(height:260) }
                        }
                    }
                    ForEach(r.stops.indices,id:\.self) { i in
                        Label(r.stops[i].name,systemImage:i == r.target ? "bell.fill":i == m.current ? "location.fill":"circle")
                            .foregroundStyle(i < (m.current ?? 0) ? Color.secondary:Color.primary)
                    }
                }.navigationTitle(r.waiting ? "승차 알림":"하차 알림")
                .toolbar { Button("알림 종료",role:.destructive) { m.stop() } }
                .sheet(isPresented:$m.choosing) {
                    NavigationStack {
                        List(r.stops.indices.filter { $0 > r.board && $0 > (m.current ?? -1) },id:\.self) { i in
                            Button(r.stops[i].name) { if !r.serviceDay.isEmpty { m.trip?.times = Array(r.times.prefix(1)) }; m.trip?.end = i; m.updateGuidance(); m.choosing = false }
                        }.navigationTitle("하차 알림 설정").toolbar { Button("닫기") { m.choosing = false } }
                    }
                }
            }
        }
    }
}
struct RouteMap:View {
    let stops:[Stop]
    var selected:Int?
    var choose:((Stop)->Void)? = nil
    @State private var fallback = false
    var body:some View {
        if NativeKakao.ready && !fallback && choose == nil {
            VStack {
                NativeKakao(stops:stops.filter { $0.lat>0 && $0.lon>0 },selected:selected) { fallback = true }.id(selected)
                Button("정류장 표시 지도") { fallback = true }.glassButtons()
            }
        } else { standard }
    }
    private var standard:some View {
        Map {
            MapPolyline(coordinates:stops.map(\.point)).stroke(.teal,lineWidth:4)
            ForEach(stops) { stop in
                Annotation(stop.name,coordinate:stop.point) {
                    Button { choose?(stop) } label: {
                        Circle().fill(stop.id == selected ? Color.orange:Color.teal).frame(width:16,height:16).overlay(Circle().stroke(.white,lineWidth:2))
                    }.buttonStyle(.plain).accessibilityLabel(stop.name)
                }
            }
        }
    }
}
struct Buses:View {
    let board:Bool
    @EnvironmentObject var m:Travel
    @State var cities:[Record] = []
    @State var city = "SEOUL"
    @State var query = ""
    @State var routes:[Record] = []
    @State var message = ""
    func search() async {
        let key = city, q = query
        do {
            let json = try await request("api/bus",["action":"routes","cityCode":key,"busNum":q])
            guard key == city && q == query else { return }
            routes = json["items"] as? [Record] ?? []
            message = routes.isEmpty ? "노선을 찾지 못했어요":""
        } catch { message = "조회 실패" }
    }
    var body:some View {
        NavigationStack {
            List {
                Picker("지역",selection:$city) {
                    Text("서울").tag("SEOUL")
                    ForEach(cities.indices,id:\.self) { i in
                        Text(str(cities[i]["cityname"])).tag(str(cities[i]["citycode"]))
                    }
                }.onChange(of:city) { _,_ in routes = [] }
                if board { NavigationLink("정류장으로 검색") { BoardSearch(city:city) } }
                HStack {
                    TextField("버스 번호",text:$query).onSubmit { Task { await search() } }
                    Button("검색") { Task { await search() } }.glassButtons()
                }
                if !message.isEmpty { Text(message) }
                ForEach(routes.indices,id:\.self) { i in
                    let route = routes[i]
                    NavigationLink {
                        BusStops(city:city,id:str(route["id"]),label:str(route["raw_no"]),board:board)
                    } label: {
                        VStack(alignment:.leading) {
                            Text(str(route["raw_no"])+"번").font(.headline)
                            Text(str(route["name"])).font(.caption)
                        }
                    }
                }
            }.navigationTitle(board ? "승차 알림":"하차 알림")
            .task { cities = (try? await request("api/bus",["action":"cities"]))?["items"] as? [Record] ?? [] }
        }
    }
}
struct BusStops:View {
    let city,id,label:String
    let board:Bool
    @EnvironmentObject var m:Travel
    @State var stops:[Stop] = []
    @State var buses:[Record] = []
    @State var vehicle = ""
    @State var query = ""
    @State var error = ""
    func load() async {
        do {
            let args = ["cityCode":city,"routeId":id]
            let json = try await request("api/bus",args.merging(["action":"stations"]){a,_ in a})
            stops = (json["items"] as? [Record] ?? []).map {
                Stop(id:num($0["ord"]),name:str($0["name"]),lat:Double(str($0["lat"])) ?? 0,lon:Double(str($0["lon"])) ?? 0)
            }.sorted { $0.id < $1.id }
            let live = try await request("api/bus",args.merging(["action":"buspos"]){a,_ in a})
            buses = live["items"] as? [Record] ?? []
            error = buses.isEmpty ? "운행 차량 정보 없음":""
        } catch { error = "버스 정보 조회 실패" }
    }
    var body:some View {
        List {
            if !error.isEmpty { Text(error) }
            Picker("차량",selection:$vehicle) {
                Text("자동 선택").tag("")
                if !board { Text("내 위치로 추적").tag("GPS") }
                ForEach(buses.indices,id:\.self) { i in
                    let bus = buses[i]
                    let name = stops.first(where:{$0.id == num(bus["ord"])})?.name ?? ""
                    Text(str(bus["veh_no"])+" · "+name).tag(str(bus["veh_no"]))
                }
            }
            ForEach(stops.indices.filter { query.isEmpty || stops[$0].name.contains(query) },id:\.self) { i in
                Button {
                    m.start(Ride(label:label,color:"#386CDD",stops:stops,city:city,route:id,vehicle:vehicle,board:board ? i : -1,end:board ? nil:i,waiting:board))
                } label: { Label(stops[i].name,systemImage:"bell") }.glassButtons()
            }
        }.navigationTitle(label+"번").searchable(text:$query).task { await load() }.refreshable { await load() }
    }
}

struct Subway:View {
    @EnvironmentObject var m:Travel
    @State var region = "수도권"
    @State var line = 0
    @State var query = ""
    @State var selected:Stop?
    let regions = ["수도권","부산","대구","대전","광주"]
    func area(_ name:String) -> String { regions.dropFirst().first { name.hasPrefix($0+" ") } ?? "수도권" }
    var body:some View {
        NavigationStack {
            List {
                HStack {
                    TextField("지하철역 검색",text:$query)
                    Picker("지역",selection:$region) { ForEach(regions,id:\.self) { Text($0) } }.labelsHidden()
                }
                if m.graph.lines.indices.contains(line) {
                    let lines = m.graph.lines.indices.filter { area(m.graph.lines[$0].name) == region }
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(lines,id:\.self) { i in
                                let l = m.graph.lines[i]
                                Button(l.name) { line = i }.tint(Color(hex:l.color)).glassButtons()
                            }
                        }
                    }
                    if query.isEmpty {
                        Atlas(region:region,graph:m.graph) { stop in
                            let options = lines.filter { m.graph.lines[$0].paths.joined().contains(stop.id) }
                            guard let first = options.first else { return }
                            if !options.contains(line) { line = first }
                            selected = stop
                        }.id(region)
                    }
                    ForEach(lines.filter { !query.isEmpty || line == $0 },id:\.self) { i in
                        let ids = NSOrderedSet(array:m.graph.lines[i].paths.flatMap{$0}).array 
                        ForEach(ids.compactMap { $0 as? Int },id:\.self) { id in
                            let stop = m.graph.stops[id]
                            if query.isEmpty || stop.name.contains(query) {
                                Button(stop.name+" · "+m.graph.lines[i].name) { line = i; selected = stop }
                            }
                        }
                    }
                } else {
                    Button("노선도 다시 불러오기") { Task { await m.load() } }
                }
            }.navigationTitle("지하철")
            .onChange(of:region) { _,value in line = m.graph.lines.firstIndex { area($0.name) == value } ?? 0 }
            .sheet(item:$selected) { stop in Station(stop:stop,line:$line) }
        }
    }
}
struct Station:View {
    @EnvironmentObject var m:Travel
    @Environment(\.dismiss) var dismiss
    let stop:Stop
    @Binding var line:Int
    @State var expanded = Set<String>()
    @State var times = false
    @State var day = 0
    @State var rows:[Ride] = []
    @State var note = ""
    var route:Line { m.graph.lines[line] }
    func load() async {
        if rows.isEmpty { note = "조회 중" }
        var list:[Ride] = []
        do {
            if times {
                list = try await m.departures(line,stop,day,today)
            } else {
                let json = try await request("api/metro",["line":route.name])
                for row in json["rows"] as? [Record] ?? [] {
                    for ids in route.paths {
                        let stops = ids.map { m.graph.stops[$0] }
                        guard let a = stops.firstIndex(where:{$0.name == str(row["station"])}),
                              let b = stops.firstIndex(where:{$0.name == str(row["end"])}),a != b else { continue }
                        let seq = a < b ? Array(stops[a...b]):Array(stops[b...a].reversed())
                        guard let i = seq.firstIndex(of:stop),i+1 < seq.count else { continue }
                        list.append(Ride(label:route.name,color:route.color,stops:seq,vehicle:str(row["no"]),board:i))
                        break
                    }
                }
                list.sort { $0.board < $1.board }
            }
            guard !Task.isCancelled else { return }
            rows = list; note = list.isEmpty ? "표시할 열차가 없어요":""
        } catch { if !Task.isCancelled { note = "조회할 수 없어요. 다른 탭을 확인해 주세요." } }
    }
    var today:Int {
        var cal = Calendar(identifier:.gregorian); cal.timeZone = TimeZone(identifier:"Asia/Seoul")!
        let w = cal.component(.weekday,from:Date())
        return w == 1 ? 2:w == 7 ? 1:0
    }
    var body:some View {
        NavigationStack {
            List {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(m.graph.lines.indices.filter { m.graph.lines[$0].paths.joined().contains(stop.id) },id:\.self) { i in
                            let item = m.graph.lines[i]
                            Button(item.name) { line = i }.tint(Color(hex:item.color)).glassButtons()
                        }
                    }
                }
                HStack {
                    ForEach(0..<3,id:\.self) { i in
                        Button(["출발","경유","도착"][i]) { m.points[i] = stop.id; dismiss(); m.tab = 0 }
                    }
                }.glassButtons()
                Picker("조회",selection:$times) { Text("실시간").tag(false); Text("시간표").tag(true) }.pickerStyle(.segmented)
                if times {
                    if line >= 19 || line == 16 { Text("열차번호가 일치하는 역별 시간표로 하차 시각 확인").font(.caption) }
                    Picker("요일",selection:$day) { Text("평일").tag(0); Text("토요일").tag(1); Text("휴일").tag(2) }.pickerStyle(.segmented)
                }
                if !note.isEmpty { Text(note) }
                ForEach(Array(Set(rows.map { $0.stops[$0.board+1].name })).sorted(),id:\.self) { name in
                    let group = rows.filter { $0.stops[$0.board+1].name == name }
                    Section(name+" 방면") {
                    ForEach(Array(group.prefix(expanded.contains(name) ? group.count:2))) { r in
                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for:.milliseconds(400))
                            m.start(r)
                        }
                    } label: {
                        HStack {
                            VStack(alignment:.leading) {
                                Text(r.stops.last!.name+"행").bold()
                                Text(r.stops[r.board+1].name+" 방면").font(.caption)
                            }
                            Spacer()
                            if r.times.isEmpty { Text("\(r.board)전") }
                            else { Text(String(format:"%02d:%02d",r.times[r.board]/60%24,r.times[r.board]%60)) }
                            Image(systemName:"bell")
                        }
                    }.disabled(times && day != today).glassButtons()
                    }
                    if group.count>2 {
                        Button(expanded.contains(name) ? "접기":times ? "전체 시간표 보기":"더보기") {
                            if expanded.contains(name) { expanded.remove(name) } else { expanded.insert(name) }
                        }.glassButtons()
                    }
                    }
                }
            }.navigationTitle(stop.name).toolbar { Button("닫기") { dismiss() } }
            .onChange(of:line) { _,_ in rows = [] }.onChange(of:times) { _,_ in rows = [] }.onAppear { day = today }
            .task(id:"\(line)-\(times)-\(day)") {
                repeat {
                    await load()
                    if times { break }
                    try? await Task.sleep(for:.seconds(15))
                } while !Task.isCancelled
            }.refreshable { await load() }
        }
    }
}

extension Travel {
    func departures(_ line:Int,_ stop:Stop,_ day:Int,_ today:Int) async throws -> [Ride] {
        let route = graph.lines[line]
        var list:[Ride] = []
                if line >= 19 || line == 16 {
                    let result = try await request("api/kric-timetable",["line":route.name,"station":stop.name,"day":["8","7","9"][day],"v":"2"])
                    for row in result["rows"] as? [Record] ?? [] {
                        let time = str(row["depart"]).filter(\.isNumber)
                        guard time.count >= 4,let h = Int(time.prefix(2)),let min = Int(time.dropFirst(2).prefix(2)),row["endsHere"] as? Bool != true else { continue }
                        let depart = (h < 3 ? h+24:h)*60+min
                        if day == today && depart < minute() { continue }
                        for path in route.paths {
                            guard let a = path.firstIndex(of:stop.id),let b = path.firstIndex(where:{graph.stops[$0].name == str(row["terminalName"]).components(separatedBy:"(")[0]}),a != b else { continue }
                            let ids = a < b ? Array(path[a...b]):Array(path[b...a].reversed())
                            list.append(Ride(label:route.name,color:route.color,stops:ids.map{graph.stops[$0]},times:[depart],service:str(row["trainNo"]),serviceDay:["8","7","9"][day],board:0))
                            break
                        }
                    }
                } else {
                let json = try await request("rail-times/\(line).json")
                guard let patterns = json["p"] as? [[Any]],let days = json["t"] as? [[[Int]]],days.indices.contains(day) else { throw URLError(.cannotParseResponse) }
                for t in days[day] where t.count >= 2 && patterns.indices.contains(t[0]) {
                    let p = patterns[t[0]]
                    guard p.count >= 2,let ids = p[0] as? [Int],let offsets = p[1] as? [Int],ids.count == offsets.count,
                          let at = ids.firstIndex(of:stop.id),at+1 < ids.count,ids.allSatisfy(graph.stops.indices.contains) else { continue }
                    let clock = offsets.map { $0+t[1] }
                    if day == today && clock[at] < minute() { continue }
                    list.append(Ride(label:route.name,color:route.color,stops:ids.map{graph.stops[$0]},times:clock,board:at))
                }
                }
                list.sort { $0.times[$0.board] < $1.times[$1.board] }

        return list
    }
}
