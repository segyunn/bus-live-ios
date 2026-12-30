import AppIntents
import Foundation
import SwiftUI
import WidgetKit

enum ArrivalKind: String, AppEnum {
    case metro, bus
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "교통수단"
    static var caseDisplayRepresentations: [ArrivalKind: DisplayRepresentation] = [
        .metro: "지하철", .bus: "버스"
    ]
}

// 위젯 자체에서 설정하여 App Group 서명 없이도 사용할 수 있습니다.
struct FavoriteArrivalIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "즐겨찾는 도착 정보"
    static var description = IntentDescription("자주 이용하는 역이나 버스 정류장을 선택하세요.")
    @Parameter(title: "교통수단", default: .metro) var kind: ArrivalKind
    @Parameter(title: "역 이름 또는 정류장 이름") var station: String?
    @Parameter(title: "노선 이름 또는 버스 번호") var route: String?
    @Parameter(title: "지하철 방면 (선택)") var direction: String?
    @Parameter(title: "버스 도시 코드 (서울: SEOUL)") var city: String?
    @Parameter(title: "버스 정류장 ID (서울: 5자리 ARS)") var stop: String?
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
    private func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private func normalize(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "·", with: "") }

    private func load(_ config: FavoriteArrivalIntent) async -> FavoriteArrivalEntry {
        let name = clean(config.station), line = clean(config.route), rail = config.kind == .metro
        var entry = FavoriteArrivalEntry(date: .now, title: name.isEmpty ? "즐겨찾는 정류장" : name, route: line, rail: rail, rows: [], checked: nil, message: "위젯을 길게 눌러 설정해 주세요")
        guard !line.isEmpty else { return entry }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "chltmddbsbus.vercel.app"
        if rail {
            guard !name.isEmpty else { return entry }
            components.path = "/api/metro"
            components.queryItems = [.init(name: "action", value: "arrival"), .init(name: "station", value: name)]
        } else {
            let city = clean(config.city), stop = clean(config.stop)
            guard !city.isEmpty, !stop.isEmpty else { return entry }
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
                let direction = normalize(clean(config.direction))
                entry.rows = (result.rows ?? []).filter { row in
                    let age = now.timeIntervalSince1970 - row.at / 1000
                    return normalize(row.line) == normalize(line) && age >= -30 && age <= 120 && row.seconds >= 0 &&
                        (direction.isEmpty || normalize(row.way ?? "").contains(direction) || normalize(row.end).contains(direction))
                }.compactMap { row in
                    let time = Date(timeIntervalSince1970: row.at / 1000 + row.seconds)
                    guard time > now else { return nil }
                    return FavoriteArrival(id: row.no, label: row.end.hasSuffix("행") ? row.end : row.end + "행", time: time, remaining: nil)
                }
                entry.checked = (result.rows ?? []).filter { normalize($0.line) == normalize(line) }.map { Date(timeIntervalSince1970: $0.at / 1000) }.max()
            } else {
                let result = try JSONDecoder().decode(BusResponse.self, from: data)
                entry.rows = (result.items ?? []).enumerated().compactMap { index, row in
                    guard row.routeNo == line || row.routeNo == line.replacingOccurrences(of: "번", with: "") else { return nil }
                    return FavoriteArrival(id: "\(row.routeId)-\(index)", label: row.nextStop ?? "", time: row.sec.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil }, remaining: row.rem)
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
