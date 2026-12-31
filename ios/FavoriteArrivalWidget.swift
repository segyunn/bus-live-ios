import AppIntents
import Foundation
import SwiftUI
import WidgetKit

// Sideloadly에서도 App Group 없이 앱에서 복사한 실제 즐겨찾기 목록을 선택할 수 있습니다.
struct WidgetFavorite: Decodable {
    let id: String
    let label: String
    let kind: String
    let station: String
    var route: String?
    var routeId: String?
    var direction: String?
    var city: String?
    var stop: String?
    var targetOrd: Int?

    static func decode(_ code: String?) -> [WidgetFavorite] {
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.livbus.app") != nil ? UserDefaults(suiteName:"group.livbus.app")?.string(forKey:"native.favoriteCode") : nil
        let code = shared ?? code
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines),
              code.hasPrefix("LB1."), code.count <= 150_000,
              let data = Data(base64Encoded: String(code.dropFirst(4))),
              let list = try? JSONDecoder().decode([WidgetFavorite].self, from: data) else { return [] }
        return Array(list.prefix(100)).filter { !$0.label.isEmpty && !$0.station.isEmpty && ["metro", "bus"].contains($0.kind) }
    }
}

struct FavoriteArrivalIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "즐겨찾는 도착 정보"
    static var description = IntentDescription("앱 즐겨찾기에서 선택하세요. 공유 권한이 없으면 LivBus 설정의 연결 코드를 사용할 수 있어요.")
    @Parameter(title: "즐겨찾기 연결") var favoriteCode: String?
    @Parameter(title: "즐겨찾기", optionsProvider: WidgetFavoriteOptions()) var favorite: String?
    @Parameter(title: "노선 / 방면", optionsProvider: WidgetDirectionOptions()) var directionChoice: String?
}

struct WidgetFavoriteOptions: DynamicOptionsProvider {
    @IntentParameterDependency<FavoriteArrivalIntent>(\.$favoriteCode) var intent
    func results() async throws -> [String] {
        WidgetFavorite.decode(intent?.favoriteCode).map(\.label)
    }
}
struct WidgetDirectionOptions: DynamicOptionsProvider {
    @IntentParameterDependency<FavoriteArrivalIntent>(\.$favorite) var intent
    func results() async throws -> [String] {
        let all = WidgetFavorite.decode(intent?.favoriteCode)
        guard let selected = all.first(where: { $0.label == intent?.favorite }) else { return [] }
        return Array(Set(all.filter { $0.kind == selected.kind && $0.station == selected.station }
            .map { [ $0.route, $0.direction ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
            .filter { !$0.isEmpty })).sorted()
    }
}

struct RefreshFavoriteArrival: AppIntent {
    static var title: LocalizedStringResource = "도착 정보 새로고침"
    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: "LivBusFavoriteArrival")
        return .result()
    }
}

struct FavoriteArrival: Identifiable {
    var id: String
    var label: String
    var time: Date?
    var remaining: Int?
    var express: Bool = false
}
struct FavoriteArrivalEntry: TimelineEntry {
    var date: Date
    var title: String
    var route: String
    var rail: Bool
    var rows: [FavoriteArrival]
    var checked: Date?
    var message: String
    var direction: String = ""
}
struct FavoriteArrivalProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FavoriteArrivalEntry {
        .init(date: .now, title: "즐겨찾는 역", route: "도착 정보", rail: true, rows: [], checked: nil, message: "위젯을 설정해 주세요")
    }
    func snapshot(for configuration: FavoriteArrivalIntent, in context: Context) async -> FavoriteArrivalEntry {
        await load(configuration)
    }
    func timeline(for configuration: FavoriteArrivalIntent, in context: Context) async -> Timeline<FavoriteArrivalEntry> {
        let entry = await load(configuration)
        var entries = [entry]
        // 도착이 지나간 시간이나 오래된 도착 정보를 계속 표시하지 않습니다.
        if !entry.rows.isEmpty {
            let expiry = entry.date.addingTimeInterval(180)
            let changes = Set(entry.rows.compactMap { $0.time }.filter { $0 > entry.date && $0 < expiry })
            for time in changes.sorted() {
                var next = entry
                next.date = time.addingTimeInterval(1)
                next.rows = entry.rows.filter { row in row.time.map { $0 > next.date } ?? true }
                next.message = "다음 갱신 대기 중"
                entries.append(next)
            }
            var expired = entry
            expired.date = expiry
            expired.rows = []
            expired.message = "다음 갱신 대기 중"
            entries.append(expired)
        }
        return Timeline(entries: entries.sorted { $0.date < $1.date }, policy: .after(entry.date.addingTimeInterval(15 * 60)))
    }

    private struct RailResponse: Decodable {
        var state: String?
        var rows: [RailRow]?
    }
    private struct RailRow: Decodable {
        var line: String
        var end: String
        var no: String
        var way: String?
        var seconds: Double
        var at: Double
        var express: Bool?
    }
    private struct BusResponse: Decodable { var items: [BusRow]?; var at: Double? }
    private struct BusRow: Decodable {
        var routeNo: String
        var routeId: String
        var rem: Int
        var sec: Double?
        var nextStop: String?
    }
    private struct StationResponse: Decodable { var items: [StationRow]? }
    private struct StationRow: Decodable {
        var ord: Int
        var name: String
        var ars_id: String?
        var node_id: String?
    }

    private func resolveStop(_ favorite: WidgetFavorite) async -> String {
        let saved = clean(favorite.stop), city = clean(favorite.city)
        if !saved.isEmpty && (city != "SEOUL" || saved.range(of: "^\\d{5}$", options: .regularExpression) != nil) { return saved }
        let route = clean(favorite.routeId)
        guard !city.isEmpty, !route.isEmpty, let ord = favorite.targetOrd else { return "" }
        var c = URLComponents()
        c.scheme = "https"; c.host = "chltmddbsbus.vercel.app"; c.path = "/api/bus"
        c.queryItems = [.init(name: "action", value: "stations"), .init(name: "cityCode", value: city), .init(name: "routeId", value: route)]
        guard let url = c.url,
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let result = try? JSONDecoder().decode(StationResponse.self, from: data),
              let row = result.items?.first(where: { $0.ord == ord && normalize($0.name) == normalize(favorite.station) }) else { return "" }
        let id = clean(city == "SEOUL" ? row.ars_id : row.node_id)
        return city == "SEOUL" && id.range(of: "^\\d{5}$", options: .regularExpression) == nil ? "" : id
    }
    private struct KricResponse:Decodable {
        struct Row:Decodable {
            var depart:String?
            var terminalName:String?
            var trainNo:String?
            var endsHere:Bool?
        }
        var rows:[Row]?
    }
    private func timetableFallback(_ entry:inout FavoriteArrivalEntry,favorite:WidgetFavorite,now:Date) async {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = TimeZone(identifier:"Asia/Seoul")!
        let serviceDate = cal.component(.hour,from:now) < 3 ? cal.date(byAdding:.day,value:-1,to:now) ?? now:now
        let weekday = cal.component(.weekday,from:serviceDate)
        var c = URLComponents()
        c.scheme="https"; c.host="chltmddbsbus.vercel.app"; c.path="/api/kric-timetable"
        c.queryItems=[.init(name:"line",value:favorite.route),.init(name:"station",value:favorite.station),.init(name:"day",value:weekday == 1 ? "9":weekday == 7 ? "7":"8"),.init(name:"v",value:"2")]
        guard let url=c.url,let (data,response)=try? await URLSession.shared.data(for:URLRequest(url:url,timeoutInterval:8)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let info=try? JSONDecoder().decode(KricResponse.self,from:data) else { return }
        let direction = normalize(clean(favorite.direction))
        entry.rows = (info.rows ?? []).compactMap { row in
            let terminal = clean(row.terminalName), raw = clean(row.depart).filter(\.isNumber)
            guard row.endsHere != true,!terminal.isEmpty, direction.isEmpty || normalize(terminal).contains(direction),raw.count >= 4,
                  let h=Int(raw.prefix(2)),let m=Int(raw.dropFirst(2).prefix(2)),m<60,
                  let date=cal.date(byAdding:.minute,value:(h<3 ? h+24:h)*60+m,to:cal.startOfDay(for:serviceDate)),date>now else { return nil }
            return FavoriteArrival(id:clean(row.trainNo)+"-"+raw,label:terminal+"행 · 시간표",time:date,remaining:nil)
        }
        if !entry.rows.isEmpty { entry.checked=now }
    }
    private func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private func normalize(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "·", with: "") }

    private func load(_ config: FavoriteArrivalIntent) async -> FavoriteArrivalEntry {
        var entry = FavoriteArrivalEntry(date: .now, title: "즐겨찾는 정류장", route: "", rail: true, rows: [], checked: nil, message: "위젯을 길게 눌러 즐겨찾기를 선택해 주세요")
        let all = WidgetFavorite.decode(config.favoriteCode)
        guard let selected = all.first(where: { $0.label == config.favorite }) else { return entry }
        let favorite = all.first(where: {
            $0.kind == selected.kind && $0.station == selected.station &&
            [ $0.route, $0.direction ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") == config.directionChoice
        }) ?? selected
        let name = favorite.station, line = clean(favorite.route), rail = favorite.kind == "metro"
        entry.title = name; entry.route = line.isEmpty ? (rail ? "지하철" : "버스") : line; entry.rail = rail
        entry.direction = clean(favorite.direction)
        var components = URLComponents()
        components.scheme = "https"
        components.host = "chltmddbsbus.vercel.app"
        if rail {
            guard !name.isEmpty else { return entry }
            components.path = "/api/metro"
            components.queryItems = [.init(name: "action", value: "arrival"), .init(name: "station", value: name)]
        } else {
            let city = clean(favorite.city), stop = await resolveStop(favorite)
            guard !city.isEmpty, !stop.isEmpty else { entry.message = "정류장 정보를 확인하지 못했어요"; return entry }
            components.path = "/api/bus"
            components.queryItems = [.init(name: "action", value: "stopArrivals"), .init(name: "cityCode", value: city), .init(name: "stopId", value: stop)]
            if name.isEmpty { entry.title = stop }
        }
        guard let url = components.url else { return entry }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { entry.message = "도착 정보 확인 실패"; return entry }
            let now = Date()
            entry.date = now
            if rail {
                let result = try JSONDecoder().decode(RailResponse.self, from: data)
                if let line = (result.rows ?? []).first(where: { line.isEmpty || normalize($0.line) == normalize(line) })?.line {
                    entry.route = line
                }
                let direction = normalize(clean(favorite.direction))
                entry.rows = (result.rows ?? []).filter { row in
                    let age = now.timeIntervalSince1970 - row.at / 1000
                    return (line.isEmpty || normalize(row.line) == normalize(line)) && age >= -30 && age <= 120 && row.seconds >= 0 &&
                        (direction.isEmpty || normalize(row.way ?? "").contains(direction) || normalize(row.end).contains(direction))
                }.compactMap { row in
                    let time = Date(timeIntervalSince1970: row.at / 1000 + row.seconds)
                    guard time > now else { return nil }
                    return FavoriteArrival(id: row.no, label: (line.isEmpty ? row.line + " · " : "") + (row.end.hasSuffix("행") ? row.end : row.end + "행"), time: time, remaining: nil, express: row.express == true)
                }
                entry.checked = (result.rows ?? []).filter { line.isEmpty || normalize($0.line) == normalize(line) }.map { Date(timeIntervalSince1970: $0.at / 1000) }.max()
            } else {
                let result = try JSONDecoder().decode(BusResponse.self, from: data)
                let fetched = result.at.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
                entry.rows = (result.items ?? []).enumerated().compactMap { index, row in
                    let routeId = clean(favorite.routeId)
                    guard routeId.isEmpty ? (line.isEmpty || row.routeNo == line || row.routeNo == line.replacingOccurrences(of: "번", with: "")) : row.routeId == routeId else { return nil }
                    return FavoriteArrival(id: "\(row.routeId)-\(index)", label: line.isEmpty ? row.routeNo + "번" : (row.nextStop ?? ""), time: row.sec.flatMap { $0 > 0 ? fetched.addingTimeInterval($0) : nil }, remaining: row.rem)
                }
                entry.checked = fetched
            }
            if rail && entry.rows.isEmpty && !line.isEmpty { await timetableFallback(&entry, favorite: favorite, now: now) }
            entry.rows = Array(entry.rows.sorted { ($0.time ?? .distantFuture) < ($1.time ?? .distantFuture) }.prefix(3))
            entry.message = "도착 정보 없음"
        } catch {
            entry.message = "도착 정보 확인 실패"
            if rail && !line.isEmpty { await timetableFallback(&entry,favorite:favorite,now:Date()); entry.rows = Array(entry.rows.sorted { ($0.time ?? .distantFuture) < ($1.time ?? .distantFuture) }.prefix(3)) }
        }
        return entry
    }
}
struct FavoriteArrivalWidgetView: View {
    let entry: FavoriteArrivalEntry

    // 색은 노선이 분명하게 지정된 경우에만 사용합니다.
    private var routeColor: Color {
        let key = entry.route.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "·", with: "")
        let colors: [String: String] = [
            "부산1호선":"#F06A00","부산2호선":"#97C000","부산3호선":"#D0A600","부산4호선":"#6683B5","부산동해선":"#006BA6","부산부산김해경전철":"#7057A0","대구1호선":"#EF1657","대구2호선":"#12A88E","대구3호선":"#F5C400","대구대경선":"#0060AA","대전1호선":"#15984A","광주1호선":"#36B54A",
            "1호선": "#0052A4", "2호선": "#00A84D", "3호선": "#EF7C1C",
            "4호선": "#00A5DE", "5호선": "#996CAC", "6호선": "#CD7C2F",
            "7호선": "#747F00", "8호선": "#E6186C", "9호선": "#BDB092",
            "수인분당선": "#E6B500", "경의중앙선": "#77C4A3", "공항철도": "#0090B5",
            "경춘선": "#0C8E72", "신분당선": "#D4003B", "서해선": "#8FC31F",
            "인천1호선": "#7CA8D5", "인천2호선": "#ED8B45"
        ]
        return Color(hex: colors[key] ?? "#388278")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(routeColor).frame(width: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.route.isEmpty ? "LivBus" : entry.route)
                        .font(.system(size: 13, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(entry.title).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                    if !entry.direction.isEmpty {
                        Text(entry.direction.contains("방면") ? entry.direction : entry.direction + " 방면")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Button(intent: RefreshFavoriteArrival()) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }.buttonStyle(.plain).accessibilityLabel("새로고침")
            }
            .frame(height: entry.direction.isEmpty ? 37 : 48, alignment: .top)
            .foregroundStyle(.white)

            if entry.rows.isEmpty {
                Spacer(minLength: 2)
                Text(entry.message).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
            } else {
                ForEach(Array(entry.rows.prefix(2).enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Rectangle().fill(.white.opacity(0.25)).frame(height: 0.5).padding(.vertical, 4) }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let time = row.time {
                            Text(time, style: .time).font(.system(size: index == 0 ? 20 : 16, weight: .bold)).monospacedDigit().lineLimit(1)
                        } else if let remaining = row.remaining {
                            Text(remaining == 0 ? "곧 도착" : "\(remaining)개 전").font(.system(size: index == 0 ? 16 : 13, weight: .bold)).lineLimit(1)
                        }
                        if row.express {
                            Text("급행").font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 3).padding(.vertical, 1)
                                .background(routeColor, in: RoundedRectangle(cornerRadius: 3))
                        }
                        Spacer(minLength: 0)
                    }.foregroundStyle(.white)
                    if !row.label.isEmpty {
                        Text(row.label).font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            Spacer(minLength: 0)
            if let checked = entry.checked {
                HStack(spacing: 2) { Text("조회"); Text(checked, style: .time) }
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
        }
        .containerBackground(Color.black, for: .widget)
    }
}
struct FavoriteArrivalWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "LivBusFavoriteArrival", intent: FavoriteArrivalIntent.self, provider: FavoriteArrivalProvider()) { entry in
            FavoriteArrivalWidgetView(entry: entry)
        }
        .configurationDisplayName("즐겨찾는 도착 정보")
        .description("자주 이용하는 버스나 지하철의 최근 조회 도착 정보를 표시합니다.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
