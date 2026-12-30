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
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines),
              code.hasPrefix("LB1."), code.count <= 150_000,
              let data = Data(base64Encoded: String(code.dropFirst(4))),
              let list = try? JSONDecoder().decode([WidgetFavorite].self, from: data) else { return [] }
        return Array(list.prefix(100)).filter { !$0.label.isEmpty && !$0.station.isEmpty && ["metro", "bus"].contains($0.kind) }
    }
}

struct FavoriteArrivalIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "즐겨찾는 도착 정보"
    static var description = IntentDescription("LivBus 설정에서 복사한 즐겨찾기를 연결하고 목록에서 선택하세요.")
    @Parameter(title: "즐겨찾기 연결") var favoriteCode: String?
    @Parameter(title: "즐겨찾기", optionsProvider: WidgetFavoriteOptions()) var favorite: String?
}

struct WidgetFavoriteOptions: DynamicOptionsProvider {
    @IntentParameterDependency<FavoriteArrivalIntent>(\.$favoriteCode) var intent
    func results() async throws -> [String] {
        WidgetFavorite.decode(intent?.favoriteCode).map(\.label)
    }
}
struct FavoriteArrival: Identifiable {
    var id: String
    var label: String
    var time: Date?
    var remaining: Int?
}
struct FavoriteArrivalEntry: TimelineEntry {
    var date: Date
    var title: String
    var route: String
    var rail: Bool
    var rows: [FavoriteArrival]
    var checked: Date?
    var message: String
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
    }
    private struct BusResponse: Decodable { var items: [BusRow]? }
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
    private func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private func normalize(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "·", with: "") }

    private func load(_ config: FavoriteArrivalIntent) async -> FavoriteArrivalEntry {
        var entry = FavoriteArrivalEntry(date: .now, title: "즐겨찾는 정류장", route: "", rail: true, rows: [], checked: nil, message: "위젯을 길게 눌러 즐겨찾기를 선택해 주세요")
        guard let favorite = WidgetFavorite.decode(config.favoriteCode).first(where: { $0.label == config.favorite }) else { return entry }
        let name = favorite.station, line = clean(favorite.route), rail = favorite.kind == "metro"
        entry.title = name; entry.route = line.isEmpty ? (rail ? "지하철" : "버스") : line; entry.rail = rail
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
                let direction = normalize(clean(favorite.direction))
                entry.rows = (result.rows ?? []).filter { row in
                    let age = now.timeIntervalSince1970 - row.at / 1000
                    return (line.isEmpty || normalize(row.line) == normalize(line)) && age >= -30 && age <= 120 && row.seconds >= 0 &&
                        (direction.isEmpty || normalize(row.way ?? "").contains(direction) || normalize(row.end).contains(direction))
                }.compactMap { row in
                    let time = Date(timeIntervalSince1970: row.at / 1000 + row.seconds)
                    guard time > now else { return nil }
                    return FavoriteArrival(id: row.no, label: (line.isEmpty ? row.line + " · " : "") + (row.end.hasSuffix("행") ? row.end : row.end + "행"), time: time, remaining: nil)
                }
                entry.checked = (result.rows ?? []).filter { line.isEmpty || normalize($0.line) == normalize(line) }.map { Date(timeIntervalSince1970: $0.at / 1000) }.max()
            } else {
                let result = try JSONDecoder().decode(BusResponse.self, from: data)
                entry.rows = (result.items ?? []).enumerated().compactMap { index, row in
                    let routeId = clean(favorite.routeId)
                    guard routeId.isEmpty ? (line.isEmpty || row.routeNo == line || row.routeNo == line.replacingOccurrences(of: "번", with: "")) : row.routeId == routeId else { return nil }
                    return FavoriteArrival(id: "\(row.routeId)-\(index)", label: line.isEmpty ? row.routeNo + "번" : (row.nextStop ?? ""), time: row.sec.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil }, remaining: row.rem)
                }
                entry.checked = now
            }
            entry.rows = Array(entry.rows.sorted { ($0.time ?? .distantFuture) < ($1.time ?? .distantFuture) }.prefix(3))
            entry.message = "도착 정보 없음"
        } catch { entry.message = "도착 정보 확인 실패" }
        return entry
    }
}
struct FavoriteArrivalWidgetView: View {
    let entry: FavoriteArrivalEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: entry.rail ? "tram.fill" : "bus.fill")
                Text(entry.route.isEmpty ? "LivBus" : entry.route).lineLimit(1).minimumScaleFactor(0.65)
            }.font(.headline).foregroundStyle(.teal)
            Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            if entry.rows.isEmpty {
                Spacer(minLength: 2)
                Text(entry.message).font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(entry.rows.prefix(2)) { row in
                    HStack(spacing: 3) {
                        Text(row.label.isEmpty ? (entry.rail ? "열차" : "버스") : row.label).font(.caption).lineLimit(1)
                        Spacer(minLength: 0)
                        if let time = row.time {
                            Text(time, style: .time).font(.subheadline.bold()).monospacedDigit()
                        } else if let remaining = row.remaining {
                            Text(remaining == 0 ? "곧 도착" : "\(remaining)개 전").font(.caption.bold())
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if let checked = entry.checked {
                HStack(spacing: 2) { Text("조회"); Text(checked, style: .time) }.font(.caption2).foregroundStyle(.secondary)
            }
        }.containerBackground(.fill.tertiary, for: .widget)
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
