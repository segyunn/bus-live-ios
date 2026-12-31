import SwiftUI
import MapKit
import CoreLocation
import WidgetKit
import UIKit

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
    var origin:String? = nil
    var terminal:String? = nil
    var position:Int? = nil
    var movingNow:Bool? = nil
    var arrivalSeconds:Int? = nil
    var expectedArrival:Date? = nil
    var direction:Int? = nil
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
            for (pi,raw) in line.paths.enumerated() {
                let p = line.name == "2호선" && pi == 0 && raw.first != raw.last ? raw + Array(raw.prefix(1)) : raw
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
            for (pi,path) in line.paths.enumerated() {
                let circle = line.name == "2호선" && pi == 0
                let full = circle ? path + path : path
                for (direction,ids) in [full,Array(full.reversed())].enumerated() {
                    guard let i = ids.firstIndex(of:leg.stops[0].id),ids.dropFirst(i).starts(with:leg.stops.map(\.id)) else { continue }
                    return Ride(label:leg.label,color:leg.color,stops:ids.map{stops[$0]},direction:circle ? direction:nil,board:i,end:i+leg.stops.count-1)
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
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved),forKey:"native.saved"); publishFavorites() }
    }
    private var skippedVehicle = ""
    private var motion = MotionRide()
    var favoriteCode:String {
        let records:[[String:Any]] = saved.compactMap { r in
            let target = r.waiting ? r.board : r.target
            guard r.stops.indices.contains(target) else { return nil }
            let station = r.stops[target].name
            let direction = r.rail ? (r.terminal ?? r.stops.last?.name ?? "") : ""
            return ["id":r.id.uuidString,"label":station+" · "+r.label+(direction.isEmpty ? "" : " · "+direction+" 방면"),"kind":r.rail ? "metro":"bus","station":station,"route":r.label,"routeId":r.route,"direction":direction,"city":r.city,"targetOrd":r.stops[target].id]
        }
        guard let data = try? JSONSerialization.data(withJSONObject:records) else { return "" }
        return "LB1."+data.base64EncodedString()
    }
    func publishFavorites() {
        if let defaults = UserDefaults(suiteName:"group.livbus.app"),
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.livbus.app") != nil {
            defaults.set(favoriteCode,forKey:"native.favoriteCode")
            WidgetCenter.shared.reloadTimelines(ofKind:"LivBusFavoriteArrival")
        }
    }
    func save(_ r:Ride) {
        var item = r
        item.vehicle = ""; item.times = []; item.serviceDay = ""; item.service = ""
        item.position = nil; item.arrivalSeconds = nil; item.expectedArrival = nil; item.movingNow = nil
        item.id = UUID()
        let target = item.target
        guard item.stops.indices.contains(target) else { return }
        saved.removeAll { $0.label == item.label && $0.city == item.city && $0.stops.indices.contains($0.target) && $0.stops[$0.target] == item.stops[target] && $0.waiting == item.waiting && $0.terminal == item.terminal }
        saved.append(item)
    }
    func nextVehicle() {
        guard var r = trip else { return }
        if r.rail && !r.times.isEmpty, let line = graph.lines.firstIndex(where:{$0.name == r.label}) {
            let old = r.id, board = r.stops[r.board], goal = r.end.map { r.stops[$0] }, legs = remaining
            Task {
                var cal = Calendar(identifier:.gregorian); cal.timeZone = TimeZone(identifier:"Asia/Seoul")!
                let w = cal.component(.weekday,from:Date()), day = w == 1 ? 2:w == 7 ? 1:0
                if let choices = try? await departures(line,board,day,day),trip?.id == old {
                    for var item in choices where item.times[item.board] > r.times[r.board] {
                        if let goal { guard let end = item.stops.indices.first(where:{$0 > item.board && item.stops[$0].id == goal.id}) else { continue }; item.end = end }
                        else if item.stops[item.board+1].id != r.stops[r.board+1].id { continue }
                        start(item,legs:legs); return
                    }
                    status = "다음 열차 없음"
                }
            }
            return
        }
        let skipped = r.vehicle
        r.vehicle = ""; r.times = []; r.service = ""; r.serviceDay = ""; r.position = nil
        r.waiting = true
        start(r,legs:remaining)
        skippedVehicle = skipped
    }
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
        publishFavorites()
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
        skippedVehicle = ""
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
                    if vehicle.isEmpty || vehicle == skippedVehicle || (!pinned.isEmpty && pinned != vehicle) { continue }
                    let pos = r.rail ? r.stops.indices.filter { r.stops[$0].name == str(row["station"]) && $0 >= max(0,(current ?? r.position ?? 0)-1) }.first : r.stops.firstIndex(where:{$0.id == num(row["ord"])})
                    guard let p = pos, p <= r.target, r.target-p < best else { continue }
                    if r.rail && pinned.isEmpty {
                        if let dir = r.direction,dir != num(row["dir"]) { continue }
                        let goal = r.waiting ? (r.end ?? r.target):r.target
                        if !r.stops.dropFirst(goal).contains(where:{$0.name == str(row["end"])}) && !(r.label == "2호선" && str(row["end"]).contains("순환") && (r.direction == nil || r.direction == num(row["dir"]))) { continue }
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
            let firstNode = max(0,min(i-1,r.stops.count-6))
            let nodes:[RouteDiagram.Node] = (firstNode..<min(firstNode+6,r.stops.count)).map { j in
                RouteDiagram.Node(name:r.stops[j].name,style:j == r.target ? "bold":"",dot:j == r.target ? "target":"stop",mark:"",chevron:i == j ? "pos-chevron-dot":"",left:j>0,right:j+1<r.stops.count,gap:false,count:"",passed:j<i)
            }
            var diagram = RouteDiagram(nodes:nodes,bubble:r.vehicle,crowd:"",crowdColor:"",ratio:0.5,passed:Double(i-firstNode)/Double(max(1,nodes.count-1)),main:r.color,line:r.color)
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
                else if let next = remaining.first { self.start(next,legs:Array(remaining.dropFirst())) }
                else { stop() }
            }
        } catch { if trip?.id == r.id { status = "갱신 지연" } }
    }
}

// Keep controls legible on the grouped backgrounds used throughout the app.
struct QuietActionStyle:ButtonStyle {
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .padding(.horizontal,10)
            .padding(.vertical,6)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:10))
            .opacity(configuration.isPressed ? 0.65:1)
            .animation(.easeOut(duration:0.15),value:configuration.isPressed)
    }
}
extension View {
    func defaultGlassControls() -> some View { self.buttonStyle(.automatic) }
    func glassButtons() -> some View { self.buttonStyle(QuietActionStyle()) }
}
struct GlassSegments<Value:Hashable>:View {
    let title:String
    @Binding var selection:Value
    let options:[(String,Value)]
    var body:some View {
        Picker(title,selection:$selection) {
            ForEach(options.indices,id:\.self) { i in
                Text(options[i].0).tag(options[i].1)
            }
        }.pickerStyle(.segmented).labelsHidden()
    }
}
struct NativeHome:View {
    @StateObject var model = Travel()
    @AppStorage("audioMode") var audio = "bluetooth"
    @AppStorage("voice") var voice = "yuna"
    private let labels = ["길찾기","승차 알림","하차 알림","지하철","설정"]
    private let icons = ["location.north.circle.fill","bus.fill","stop.circle.fill","tram.fill","gearshape.fill"]
    @ViewBuilder private func visible(_ tab:Int) -> some View {
        switch tab {
        case 0: Plan()
        case 1: Buses(board:true)
        case 2: Buses(board:false)
        case 3: Subway()
        default: Preferences()
        }
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text("LivBus").font(.system(size:30,weight:.heavy,design:.default)).tracking(-1.6)
                    .foregroundStyle(Color(uiColor:.label))
                Text(str(Bundle.main.infoDictionary?["CFBundleShortVersionString"]))
                    .font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await model.load(); await model.refresh() }
                } label: {
                    Image(systemName:"arrow.clockwise").font(.system(size:18,weight:.semibold))
                        .frame(width:42,height:42)
                        .background(Color(uiColor:.secondarySystemBackground),in:Circle())
                }.buttonStyle(.plain).accessibilityLabel("새로고침")
            }.padding(.horizontal,20).padding(.top,8).padding(.bottom,10)
            visible(model.tab)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .background(Color(uiColor:.systemBackground).ignoresSafeArea())
        .safeAreaInset(edge:.bottom,spacing:0) {
            HStack(spacing:2) {
                ForEach(labels.indices,id:\.self) { i in
                    Button { model.tab = i } label: {
                        VStack(spacing:4) {
                            Image(systemName:icons[i]).font(.system(size:21,weight:.semibold))
                            Text(labels[i]).font(.system(size:10,weight:.bold)).lineLimit(1)
                        }
                        .foregroundStyle(model.tab == i ? Color(hex:"#386DE8") : Color(uiColor:.secondaryLabel))
                        .frame(maxWidth:.infinity,minHeight:52)
                        .background(model.tab == i ? Color(hex:"#386DE8").opacity(0.09) : .clear,in:Capsule())
                        .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(model.tab == i ? .isSelected : [])
                }
            }
            .padding(5)
            .background(.regularMaterial,in:Capsule())
            .overlay(Capsule().stroke(Color(uiColor:.separator).opacity(0.45),lineWidth:1))
            .shadow(color:.black.opacity(0.08),radius:10,y:3)
            .padding(.horizontal,14).padding(.bottom,4)
        }
        .tint(Color(hex:"#386DE8"))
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
                        Button(ride.label+" · "+ride.stops[max(0,ride.target)].name) { m.start(ride) }.glassButtons()
                    }.onDelete { m.saved.remove(atOffsets:$0) }
                }
                Section("위젯") {
                    Button("즐겨찾기 연결 코드 복사") { UIPasteboard.general.string = m.favoriteCode }.glassButtons()
                    Button("위젯 새로고침") { m.publishFavorites(); WidgetCenter.shared.reloadTimelines(ofKind:"LivBusFavoriteArrival") }.glassButtons()
                }
                Text("LivBus "+str(Bundle.main.infoDictionary?["CFBundleShortVersionString"]))
            }.navigationTitle("설정").toolbar(.hidden,for:.navigationBar)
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
                            Button("하차 위치") { m.choosing = true }.glassButtons()
                            if r.waiting { Button("탑승 완료") { m.boarded() }.glassButtons() }
                            Button("저장",systemImage:"star") {
                                m.save(r)
                            }.labelStyle(.iconOnly)
                        }.glassButtons()
                        if r.waiting && (!r.vehicle.isEmpty || !r.times.isEmpty) {
                            Button("미탑승 (다음 차량 안내)") { m.nextVehicle() }.glassButtons()
                        }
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
                    }.glassButtons().accessibilityLabel(stop.name)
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
            }.navigationTitle(board ? "승차 알림":"하차 알림").toolbar(.hidden,for:.navigationBar)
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
        } catch { self.error = "버스 정보 조회 실패" }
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
                                Button(stop.name+" · "+m.graph.lines[i].name) { line = i; selected = stop }.glassButtons()
                            }
                        }
                    }
                } else {
                    Button("노선도 다시 불러오기") { Task { await m.load() } }.glassButtons()
                }
            }.navigationTitle("지하철").toolbar(.hidden,for:.navigationBar)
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
    @State var past = Set<String>()
    @State var times = false
    @State var full = false
    @State var day = 0
    @State var rows:[Ride] = []
    @State var note = ""
    @State var trainMap = false
    @State var selectedDirection = 0
    var route:Line { m.graph.lines[line] }
    var today:Int {
        var cal = Calendar(identifier:.gregorian); cal.timeZone = TimeZone(identifier:"Asia/Seoul")!
        let w = cal.component(.weekday,from:Date())
        return w == 1 ? 2:w == 7 ? 1:0
    }
    var regional:Bool { line >= 19 || line == 16 }
    func distance(_ r:Ride)->Int { max(0,r.board-(r.position ?? 0)) }
    func passed(_ r:Ride)->Bool {
        if times { return day == today && r.times.indices.contains(r.board) && r.times[r.board] < minute() }
        return (r.position ?? 0) > r.board
    }
    func heading(_ r:Ride)->String {
        let next = r.stops[r.board+1].name
        if r.label == "2호선",let dir = r.direction, (r.terminal == "내선순환" || r.terminal == "외선순환") {
            return next+" 방면 · "+(dir == 0 ? "내선순환":"외선순환")
        }
        return next+" 방면"
    }
    func load() async {
        if rows.isEmpty { note = "조회 중" }
        var list:[Ride] = []
        let requested = line, timetable = times, requestedDay = day
        do {
            if timetable {
                list = try await m.departures(requested,stop,requestedDay,today,includePast:true)
            } else {
                async let positions = request("api/metro",["line":route.name])
                async let arrivalData = request("api/metro",["action":"arrival","station":stop.name])
                let json = try await positions
                let arrivals = (try? await arrivalData)?["rows"] as? [Record] ?? []
                for row in json["rows"] as? [Record] ?? [] {
                    let vehicle = str(row["no"]), terminal = str(row["end"]), dir = num(row["dir"])
                    guard !vehicle.isEmpty else { continue }
                    let etaRow = arrivals.first { str($0["line"]) == route.name && str($0["no"]) == vehicle }
                    let eta = etaRow.flatMap { row -> Int? in
                        guard let secs = Double(str(row["seconds"])),let at = Double(str(row["at"])),abs(Date().timeIntervalSince1970-at/1000)<120 else { return nil }
                        return max(0,Int(secs - (Date().timeIntervalSince1970-at/1000)))
                    }
                    for (pi,ids) in route.paths.enumerated() {
                        let circle = route.name == "2호선" && pi == 0 && (terminal.contains("순환") || terminal == "성수" || terminal == "신도림")
                        let base = ids.map { m.graph.stops[$0] }
                        guard base.contains(stop),base.contains(where:{$0.name == str(row["station"])}) else { continue }
                        var seq:[Stop]
                        if circle {
                            let oriented = dir == 0 ? base:Array(base.reversed())
                            guard let a = oriented.firstIndex(where:{$0.name == str(row["station"])}) else { continue }
                            let cycle = Array(oriented[a...])+Array(oriented[..<a])
                            if terminal.contains("순환") { seq = cycle + cycle }
                            else if let end = cycle.dropFirst().firstIndex(where:{$0.name == terminal}) { seq = Array(cycle[...end]) }
                            else { continue }
                        } else {
                            guard let a = base.firstIndex(where:{$0.name == str(row["station"])}),
                                  let z = base.firstIndex(where:{$0.name == terminal}),a != z else { continue }
                            seq = a < z ? Array(base[...z]):Array(base[z...].reversed())
                        }
                        guard let i = seq.firstIndex(of:stop),i+1 < seq.count,let pos = seq.firstIndex(where:{$0.name == str(row["station"])}) else { continue }
                        let displayEnd = circle && terminal.contains("순환") ? (dir == 0 ? "내선순환":"외선순환"):terminal
                        list.append(Ride(label:route.name,color:route.color,stops:seq,vehicle:vehicle,terminal:displayEnd,position:pos,movingNow:num(row["status"]) == 2,arrivalSeconds:eta,expectedArrival:eta.map { Date().addingTimeInterval(Double($0)) },direction:dir,board:i))
                        break
                    }
                }
                list.sort { distance($0)<distance($1) }
            }
            guard !Task.isCancelled,line == requested,times == timetable,day == requestedDay else { return }
            rows = list; note = list.isEmpty ? "표시할 열차가 없어요":""
        } catch { if !Task.isCancelled { note = "조회할 수 없어요. 다른 탭을 확인해 주세요." } }
    }
    func choose(_ ride:Ride) {
        var r = ride
        if passed(r) && !times { r.board = r.position ?? r.board; r.waiting = false; r.end = min(r.board+1,r.stops.count-1) }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(300))
            m.start(r)
            if !r.waiting { m.choosing = true }
        }
    }
    func clock(_ value:Int)->String { String(format:"%02d:%02d",value/60%24,value%60) }
    @ViewBuilder func row(_ r:Ride) -> some View {
        HStack {
            Button { choose(r) } label: {
                HStack {
                    VStack(alignment:.leading) {
                        let name = r.terminal ?? r.stops.last!.name
                        Text(name.contains("순환") ? name:name+"행").bold()
                        TimelineView(.periodic(from:.now,by:3)) { context in
                            let origin = r.origin ?? (times && r.times.count > 1 ? r.stops.first?.name:nil)
                            let arrival = times && r.times.indices.contains(r.board) ? clock(r.times[r.board]) : r.expectedArrival.map { date in
                                let formatter = DateFormatter(); formatter.dateFormat = "HH:mm"; formatter.timeZone = TimeZone(identifier:"Asia/Seoul")
                                return formatter.string(from:date)
                            }
                            let values = [origin.flatMap { $0.isEmpty ? nil:$0+"발" },arrival.map{$0+" 도착"}].compactMap{$0}
                            if !values.isEmpty { Text(values[Int(context.date.timeIntervalSince1970/3)%values.count]).font(.caption).foregroundStyle(.secondary).contentTransition(.opacity).animation(.easeInOut(duration:0.25),value:Int(context.date.timeIntervalSince1970/3)) }
                        }
                    }
                    Spacer()
                    VStack(alignment:.trailing) {
                        if times && r.times.indices.contains(r.board) {
                            let diff = r.times[r.board]-minute()
                            Text(full || day != today ? clock(r.times[r.board]) : diff < 0 ? "지남":diff == 0 ? "곧 도착":"\(diff)분").bold().monospacedDigit()
                            if !full && r.times.count > 1,let pos = r.times.lastIndex(where:{$0 <= minute()}),r.stops.indices.contains(pos),day == today { Text(r.stops[pos].name+" 부근").font(.caption) }
                        } else {
                            Text(passed(r) ? "지남":distance(r) == 0 ? "도착":"\(distance(r))전"+(r.arrivalSeconds.map{" · \(($0+59)/60)분"} ?? "")).bold().monospacedDigit()
                            if let i = r.position,r.stops.indices.contains(i) { Text(r.stops[i].name+(r.movingNow == true ? " 출발":" 정차")).font(.caption) }
                        }
                    }
                    Image(systemName:"bell")
                }
            }.disabled(times && (day != today || passed(r))).buttonStyle(.plain)
            Button { m.save(r) } label: { Image(systemName:"star") }.buttonStyle(.borderless).accessibilityLabel("즐겨찾기 추가")
        }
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
                }
                GlassSegments(title:"조회",selection:$times,options:[("실시간",false),("시간표",true)])
                if times {
                    HStack {
                        GlassSegments(title:"요일",selection:$day,options:[("평일",0),("토요일",1),("휴일",2)])
                        Button(full ? "다가오는 열차":"전체 시간표 보기") { full.toggle() }.font(.caption).glassButtons()
                    }
                } else if route.name == "2호선",route.paths.first?.contains(stop.id) == true {
                    Button("순환선 열차 선택",systemImage:"tram") { trainMap = true }.glassButtons()
                }
                if !note.isEmpty { Text(note) }
                ForEach(Array(Set(rows.map(heading))).sorted(),id:\.self) { name in
                    let group = rows.filter { heading($0) == name }
                    let upcoming = group.filter{ !passed($0) }
                    let earlier = group.filter{ passed($0) }
                    Section(name) {
                        ForEach(Array((full && times ? group:upcoming).prefix(full && times || expanded.contains(name) ? group.count:2))) { r in row(r) }
                        if !times && upcoming.count>2 {
                            Button(expanded.contains(name) ? "접기":"더보기") { if expanded.contains(name) { expanded.remove(name) } else { expanded.insert(name) } }.glassButtons()
                        }
                        if !times && !earlier.isEmpty && (expanded.contains(name) || upcoming.count<=2) {
                            Button(past.contains(name) ? "지난 열차 숨기기":"이미 지나간 열차 확인") { if past.contains(name) { past.remove(name) } else { past.insert(name) } }.glassButtons()
                            if past.contains(name) { ForEach(earlier) { r in row(r) } }
                        }
                    }
                }
            }.listStyle(.insetGrouped).navigationTitle(stop.name).toolbar { Button("닫기") { dismiss() } }
            .onChange(of:line) { _,_ in rows = []; expanded = []; past = []; times = regional }
            .onChange(of:times) { _,_ in rows = []; expanded = []; past = [] }
            .onAppear { day = today; times = regional }
            .sheet(isPresented:$trainMap) {
                if let ids = route.paths.first {
                    CircleTrainPicker(stops:ids.map{m.graph.stops[$0]},rows:rows,selectedDirection:$selectedDirection) { r in trainMap = false; choose(r) }
                }
            }
            .task(id:"\(line)-\(times)-\(day)") {
                repeat {
                    await load()
                    try? await Task.sleep(for:.seconds(times ? 60:15))
                } while !Task.isCancelled
            }.refreshable { await load() }
        }
    }
}

struct CircleTrainPicker:View {
    let stops:[Stop]
    let rows:[Ride]
    @Binding var selectedDirection:Int
    let choose:(Ride)->Void
    @Environment(\.dismiss) var dismiss
    var ordered:[Stop] { selectedDirection == 0 ? stops:Array(stops.reversed()) }
    var counts:Int { ordered.count }
    var body:some View {
        NavigationStack {
            VStack {
                GlassSegments(title:"방향",selection:$selectedDirection,options:[("내선순환",0),("외선순환",1)]).padding(.horizontal)
                if counts > 0 {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing:0) {
                                ForEach(0..<(counts*3),id:\.self) { i in
                                    let station = ordered[i%counts]
                                    let trains = rows.filter { r in
                                        r.direction == selectedDirection && (r.terminal == "내선순환" || r.terminal == "외선순환" || r.terminal == "성수" || r.terminal == "신도림") && r.position.map { r.stops.indices.contains($0) && r.stops[$0].id == station.id } == true
                                    }
                                    HStack {
                                        Text(station.name).frame(maxWidth:.infinity,alignment:.trailing)
                                        ZStack {
                                            Rectangle().fill(Color.green).frame(width:3)
                                            Circle().fill(Color(uiColor:.systemBackground)).overlay(Circle().stroke(Color.green,lineWidth:3)).frame(width:14,height:14)
                                        }.frame(width:28,height:62)
                                        ScrollView(.horizontal,showsIndicators:false) {
                                            HStack(spacing:4) {
                                                ForEach(trains) { r in
                                                    Button { choose(r) } label: { Text(r.vehicle+" "+(r.movingNow == true ? "출발":"정차")).font(.caption).padding(6).background(Color.green.opacity(0.18),in:RoundedRectangle(cornerRadius:6)) }
                                                }
                                            }
                                        }.frame(maxWidth:.infinity).offset(y:trains.first?.movingNow == true ? 15:0)
                                    }.frame(height:62).id(i)
                                    .onAppear {
                                        if i == 0 { proxy.scrollTo(counts,anchor:.top) }
                                        if i == counts*3-1 { proxy.scrollTo(counts-1,anchor:.top) }
                                    }
                                }
                            }
                        }.onAppear { proxy.scrollTo(counts,anchor:.top) }
                        .onChange(of:selectedDirection) { _,_ in proxy.scrollTo(counts,anchor:.top) }
                    }
                }
            }.navigationTitle("열차 선택").toolbar { Button("닫기") { dismiss() } }
        }
    }
}

extension Travel {
    func departures(_ line:Int,_ stop:Stop,_ day:Int,_ today:Int,includePast:Bool = false) async throws -> [Ride] {
        let route = graph.lines[line]
        var list:[Ride] = []
                if line >= 19 || line == 16 {
                    let result = try await request("api/kric-timetable",["line":route.name,"station":stop.name,"day":["8","7","9"][day],"v":"2"])
                    for row in result["rows"] as? [Record] ?? [] {
                        let time = str(row["depart"]).filter(\.isNumber)
                        guard time.count >= 4,let h = Int(time.prefix(2)),let min = Int(time.dropFirst(2).prefix(2)),row["endsHere"] as? Bool != true else { continue }
                        let depart = (h < 3 ? h+24:h)*60+min
                        if !includePast && day == today && depart < minute() { continue }
                        for path in route.paths {
                            guard let a = path.firstIndex(of:stop.id),let b = path.firstIndex(where:{graph.stops[$0].name == str(row["terminalName"]).components(separatedBy:"(")[0]}),a != b else { continue }
                            let ids = a < b ? Array(path[a...b]):Array(path[b...a].reversed())
                            list.append(Ride(label:route.name,color:route.color,stops:ids.map{graph.stops[$0]},times:[depart],service:str(row["trainNo"]),serviceDay:["8","7","9"][day],origin:str(row["originName"]),terminal:str(row["terminalName"]),board:0))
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
                    if !includePast && day == today && clock[at] < minute() { continue }
                    list.append(Ride(label:route.name,color:route.color,stops:ids.map{graph.stops[$0]},times:clock,board:at))
                }
                }
                list.sort { $0.times[$0.board] < $1.times[$1.board] }

        return list
    }
}
