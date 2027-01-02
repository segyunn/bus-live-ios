import SwiftUI
import CoreText

struct RouteDiagram: Codable, Hashable {
    struct Node: Codable, Hashable {
        var name, style, dot, mark, chevron: String
        var left, right, gap: Bool
        var count: String
        var passed: Bool
        var alertKind: String? = nil
        var isAlight: Bool? = nil
        var nameParts: [String]? = nil
        var subName: String? = nil
        var alightMarker: Bool { isAlight == true || dot == "alight" || mark == "하차" }
    }
    var nodes: [Node]
    var bubble, crowd, crowdColor: String
    var ratio, passed: Double
    var main, line: String
    var waveEnabled: Bool? = nil
    var waveStart: Double? = nil
    var waveEnd: Double? = nil
    var terminalGrayStart: Double? = nil
    struct Transfer: Codable, Hashable { var name, color, ink: String }
    var displayTarget: String? = nil
    var guidance: String? = nil
    var boarding: Bool? = nil
    var statusName: String? = nil
    var statusTail: String? = nil
    var statusTransfers: [Transfer]? = nil
    var targetTransfers: [Transfer]? = nil
}

extension Color {
    init(hex: String, shade: Double = 1, whiteMix: Double = 0) {
        let raw = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        // CSS shorthand (#fff 등)을 RGB 6자리로 확장합니다.
        let rgb = raw.count == 3 ? raw.map { String(repeating: String($0), count: 2) }.joined() : raw
        let value = rgb.count == 6 ? (UInt32(rgb, radix: 16) ?? 0x64748B) : 0x64748B
        let mix = min(1, max(0, whiteMix))
        func channel(_ value: UInt32) -> Double {
            min(1, Double(value & 255) / 255 * shade) * (1 - mix) + mix
        }
        self.init(red: channel(value >> 16), green: channel(value >> 8), blue: channel(value))
    }

    // 검은 실시간 현황에서만 원래 노선색에 흰색을 살짝 섞어 가독성을 높여요.
    static let liveETA = Color(hex: "#8ED8FF")
    static func liveRoute(_ hex: String) -> Color { Color(hex: hex, whiteMix: 0.23) }
}

// 웹 화면과 같은 Pretendard 를 써요. 크기는 고정이라 노선도 자리가 밀리지 않아요.
extension Font {
    static func app(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        let name = weight == .black ? "Black" : weight == .heavy ? "ExtraBold" : weight == .bold ? "Bold"
            : weight == .semibold ? "SemiBold" : weight == .regular ? "Regular" : "Medium"
        return .custom("Pretendard-" + name, fixedSize: size)
    }
}

private func textWidth(_ text: String, size: CGFloat, face: String) -> CGFloat {
    let font = CTFontCreateWithName(("Pretendard-" + face) as CFString, size, nil)
    let styled = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(styled), nil, nil, nil))
}

private let dotFill = Color.white
private let passedFill = Color(hex: "#94A3B8")
private let muted = Color(hex: "#94A3B8")
private let faint = Color(hex: "#A3AEBD")
private let passedLine = Color(hex: "#475569")

struct RouteHeader: View {
    var number, endpoints, highlight, rest, detail: String
    var numberColor: Color
    var unit = "번"
    var guidance = ""
    var countTint: Color = Color(hex: "#FF6B5E")

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                RouteNumber(number: number, color: numberColor, size: 28, unit: unit)
                Spacer(minLength: 0)
                StopCount(highlight: highlight, rest: rest, size: 28, tint: countTint)
            }
            RouteInfoRow(endpoints: endpoints, detail: detail, guidance: guidance)
        }
    }
}

// "340(평일)번"의 괄호 부분은 웹처럼 작게 써요.
struct RouteNumber: View {
    var number: String
    var color: Color
    var size: CGFloat
    var unit = "번" // 지하철은 「2호선」 뒤에 아무것도 붙이지 않아요.
    var fitScale: CGFloat = 0.6

    var body: some View {
        let main = String(number.prefix { $0 != "(" })
        (Text(main).font(.app(size, .black)).foregroundColor(color)
            + Text(String(number.dropFirst(main.count))).font(.app(size * 0.55, .black)).foregroundColor(color)
            + Text(unit).font(.app(size * 0.72, .heavy)).foregroundColor(.white))
            .lineLimit(1).minimumScaleFactor(fitScale).allowsTightening(fitScale < 0.6)
    }
}

struct StopCount: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var highlight, rest: String
    var size: CGFloat
    var tint: Color = Color(hex: "#FF6B5E")

    var body: some View {
        // 빨간 「3개」는 같은 크기로 써요. 한글이 커 보여서 번호보다 조금 작게 하고, 「전」은 「번」 크기예요.
        // 폭 없는 글자로 줄 높이를 맞춰 번호와 같은 밑줄에 놓여요.
        (Text("\u{200B}").font(.app(size, .black))
            + Text(highlight).font(.app(size * 0.9, .black)).foregroundColor(tint)
            + Text(rest).font(.app(size * 0.72, .heavy)).foregroundColor(.white))
            .lineLimit(1).minimumScaleFactor(0.7)
            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
    }
}

// 급행은 종착역 뒤에 동일한 빨간 배지로 표시해요.
struct ExpressDestinationLabel: View {
    var text: String
    var size: CGFloat
    var color: Color = .white
    var weight: Font.Weight = .semibold
    var body: some View {
        HStack(spacing: 3) {
            Text(String(text.dropLast(3))).font(.app(size, weight)).foregroundColor(color)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text("급행").font(.app(size * 0.72, .heavy)).foregroundColor(.white)
                .padding(.horizontal, size * 0.24)
                .frame(height: size * 0.94)
                .background(Color(hex: "#E03131"), in: RoundedRectangle(cornerRadius: min(3, size * 0.18)))
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
// 번호 아래 줄: 왼쪽 기점–종점, 오른쪽 도착 시간. 겹치면 기점과 종점을 각각 줄여요.
struct RouteInfoRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var endpoints, detail: String
    var endpointsSize: CGFloat = 12
    var detailSize: CGFloat = 14
    var guidance = ""
    var detailColor = Color.liveETA

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            names.font(.app(endpointsSize, .semibold)).foregroundColor(.white.opacity(0.85))
            Spacer(minLength: 0)
            if !guidance.isEmpty {
                Text(guidance).font(.app(10, .bold)).foregroundColor(.white.opacity(0.95))
                    .lineLimit(1).minimumScaleFactor(0.65).allowsTightening(true)
                    .layoutPriority(1)
            }
            if !detail.isEmpty {
                Text(shortDetail).font(.app(detailSize, .bold)).foregroundColor(detailColor)
                    .lineLimit(1).fixedSize().layoutPriority(2)
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
            }
        }
        .frame(height: 17)
    }

    @ViewBuilder private var names: some View {
        let parts = endpoints.components(separatedBy: " - ")
        if parts.count == 2 {
            HStack(spacing: 0) {
                Text(parts[0]).lineLimit(1)
                Text(" - ").fixedSize()
                Text(parts[1]).lineLimit(1)
            }
        } else if endpoints.hasSuffix(" 급행") {
            ExpressDestinationLabel(text: endpoints, size: endpointsSize, color: .white.opacity(0.85))
        } else {
            Text(endpoints).lineLimit(1)
        }
    }

    // 웹의 "약 13분 25초 후 도착"은 "13분 25초 후"로 줄여요. 갱신 시각 같은 뒷말은 빼요.
    private var shortDetail: String {
        let first = detail.components(separatedBy: " · ").first ?? detail
        if first.contains("정보가 아직 없") { return "시간 정보 없음" }
        guard first.hasSuffix(" 후 도착") else { return first }
        let text = first.dropLast(3)
        return String(text.hasPrefix("약 ") ? text.dropFirst(2) : text)
    }
}

// 환승 안내에서 색으로 강조할 노선 이름이에요.
struct TransferMark: Equatable {
    var line = "", color = ""
}

struct LockActivityCard: View {
    var header: RouteHeader
    var diagram: RouteDiagram
    var tick = 0
    var status, target: String
    var allowWave = true
    var rotation = 0
    var slid = false
    var nameStep = 0
    var transfer = ""
    var transferMark = TransferMark()

    var body: some View {
        VStack(spacing: 4) {
            header.padding(.horizontal, 6)
            RouteCard(diagram: diagram, tick: tick, allowWave: allowWave, rotation: rotation, slid: slid, nameStep: nameStep)
            StatusRow(status: status, target: target, diagram: diagram, rotation: rotation, slid: slid, transfer: transfer, transferMark: transferMark)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

enum IslandLayout {
    static let numberSize: CGFloat = 27
    // 긴 지하철 이름은 펼친 아일랜드 왼쪽 칸의 아이콘 옆에 전부 들어가도록 먼저 줄여요.
    static func routeSize(_ number: String, rail: Bool) -> CGFloat {
        guard rail, number.count > 3 else { return numberSize }
        return min(numberSize, 80 / CGFloat(number.count))
    }
    static let countSize: CGFloat = 27
    // 펼친 화면의 역명과 '방화 행'은 같은 글자 크기를 사용합니다.
    static let destinationSize: CGFloat = 13
    // 화면이 둥글게 잘리는 위쪽 모서리에서 두 제목을 조금 안으로 들여요.
    static let sideInset: CGFloat = 14
    static let topMargin: CGFloat = 10
    static let headlineHeight: CGFloat = 36
    // 큰 글씨와 기점·종점 줄 사이에 여백을 남겨 서로 겹치지 않게 해요.
    static let detailsTopInset: CGFloat = -10

    static func headline<Label: View>(_ label: Label, edge: Edge.Set) -> some View {
        label.fixedSize(horizontal: false, vertical: true)
            .frame(height: headlineHeight)
            .padding(edge, sideInset)
    }
}

struct CompactIslandLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var text: String
    var color: Color
    var narrow = false // 한쪽에만 뜨는 작은 표시는 "곧 도착"이 들어가게 줄여요.

    var body: some View {
        let small = narrow && text == "곧 도착"
        Text(text).font(.app(small ? 12 : 16, .semibold)).foregroundColor(color)
            .lineLimit(1).allowsTightening(true).minimumScaleFactor(small ? 0.45 : 0.7)
            .layoutPriority(small ? 1 : 0)
            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
    }
}

// 펼친 아일랜드의 카메라 아래에 배치되는 내용. 잠금 화면은 이 여백을 쓰지 않아요.
struct ExpandedIslandDetails: View {
    var endpoints, detail, status, target: String
    var diagram: RouteDiagram
    var tick = 0
    var allowWave = true
    var rotation = 0
    var slid = false
    var nameStep = 0
    var transfer = ""
    var transferMark = TransferMark()
    var rail = false

    var body: some View {
        VStack(spacing: 0) {
            RouteInfoRow(endpoints: endpoints, detail: detail, endpointsSize: rail ? IslandLayout.destinationSize : 11.5, detailSize: 13, guidance: diagram.guidance ?? "", detailColor: Color.liveETA)
                .padding(.horizontal, 14).padding(.bottom, 1)
            RouteCard(diagram: diagram, tick: tick, density: .island, allowWave: allowWave, rotation: rotation, slid: slid, nameStep: nameStep).padding(.horizontal, 12)
            StatusRow(status: status, target: target, diagram: diagram, compact: true, rotation: rotation, slid: slid, transfer: transfer, transferMark: transferMark).padding(.horizontal, 16)
        }
    }
}

struct RouteCard: View {
    enum Density { case standard, island }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    var diagram: RouteDiagram
    var tick = 0
    var density: Density = .standard
    var allowWave = true
    var rotation = 0
    var slid = false
    var nameStep = 0
    private var dotY: CGFloat { density == .island ? 16 : 23 }
    private var labelTop: CGFloat { density == .island ? 26.5 : 36 }
    private var bubbleHeight: CGFloat { density == .island ? 9 : 12 }
    private var labelFontSize: CGFloat { density == .island ? IslandLayout.destinationSize : 9.5 }
    // 확대 아일랜드에서만 두 줄의 13pt 글자가 잘리지 않도록 줄 높이를 확보해요.
    private var labelHeight: CGFloat { density == .island ? 31 : 9.5 * 2.48 }
    private var labelInset: CGFloat { density == .island ? 3 : 7 }

    var body: some View {
        GeometryReader { geometry in
            let slot = geometry.size.width / CGFloat(max(diagram.nodes.count, 1))
            let line = Color.liveRoute(diagram.line)
            ZStack(alignment: .topLeading) {
                // 선, 지나온 구간, 빛을 모두 둥근 선 모양 안에서만 보여줘요.
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(line)
                    Rectangle().fill(passedLine).frame(width: geometry.size.width * diagram.passed)
                    // 중간 종착역 뒤는 지나온 구간과 같은 색. 원과 생략 구간은 기존 마스크를 사용해요.
                    if let terminal = diagram.terminalGrayStart {
                        let start = geometry.size.width * CGFloat(min(1, max(0, terminal)))
                        Rectangle().fill(passedLine)
                            .frame(width: max(0, geometry.size.width - start))
                            .offset(x: start)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .mask(track(slot: slot, width: geometry.size.width))
                ForEach(diagram.nodes.indices, id: \.self) { i in
                    let node = diagram.nodes[i]
                    let x = slot * (CGFloat(i) + 0.5)
                    if node.gap { gap(node.count).position(x: slot * CGFloat(i + 1), y: dotY) }
                    if (!node.dot.isEmpty || node.alightMarker) && (node.chevron != "dot" || node.alightMarker) {
                        dot(node).position(x: x, y: dotY).zIndex(node.alightMarker ? 3 : 0)
                    }
                    nameLabel(node, width: max(0, slot - labelInset))
                        .foregroundColor(node.style == "alert" ? Color(hex: "#FF6B5E") : node.style == "passed" || node.style == "skipped-stop" ? faint : .white)
                        .frame(width: max(0, slot - labelInset), height: labelHeight, alignment: .top)
                        .position(x: x, y: labelTop + labelHeight / 2)
                }
                // 선과 역 테두리의 빛을 같은 하나의 그라데이션으로 그려 위상이 어긋나지 않아요.
                if allowWave && !reduceMotion && !luminanceReduced && diagram.waveEnabled != false {
                    wave(slot: slot, width: geometry.size.width)
                        .mask(waveMask(slot: slot, width: geometry.size.width))
                        .allowsHitTesting(false)
                }
                if let index = diagram.nodes.firstIndex(where: { !$0.chevron.isEmpty }) {
                    let between = diagram.nodes[index].chevron == "between"
                    let x = slot * (CGFloat(index) + 0.5 + (between ? diagram.ratio : 0))
                    // 원과 주변 빛, 말풍선이 같은 속도로 함께 움직여요.
                    chevron.geometryGroup().position(x: x, y: dotY)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: tick)
                    if !diagram.bubble.isEmpty {
                        bubble(x: x, width: geometry.size.width).geometryGroup()
                            .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: tick)
                    }
                }
            }
        }
        .frame(height: labelTop + labelHeight)
        .accessibilityElement(children: .combine)
    }

    // 의미 단위는 웹에서 전달하고, 구버전 웹에서도 주요 역명은 같은 기준으로 나눠요.
    private func nameLayout(_ node: RouteDiagram.Node, width: CGFloat) -> (lines: [String], scale: CGFloat, roll: Bool, note: String?) {
        let strong = node.style == "bold" || node.style == "alert"
        func measure(_ line: String) -> CGFloat {
            textWidth(line, size: labelFontSize, face: strong ? "ExtraBold" : (density == .island ? "SemiBold" : "Medium"))
        }
        let available = max(1, width - 2)
        var name = node.name
        var note: String? = nil
        for suffix in ["(미정차)", "(통과)"] where name.hasSuffix(" " + suffix) {
            name = String(name.dropLast(suffix.count + 1))
            note = suffix
            break
        }
        if note == nil, let sub = node.subName, !sub.isEmpty { note = sub }
        let shown = note == "(통과)" || note == "(미정차)" ? 1 : 2
        let overrides: [String: [String]] = [
            "성신여대입구": ["성신여대", "입구"],
            "동대문역사문화공원": ["동대문역사", "문화공원"],
            "천호역3번출구.현대백화점": ["천호역", "3번출구.", "현대백화점"],
            "사랑플러스병원건강검진센터": ["사랑플러스", "병원건강", "검진센터"]
        ]
        let semantic = node.nameParts.flatMap { $0.joined() == name && $0.count > 1 ? $0 : nil } ?? overrides[name]
        let pieces = semantic ?? name.map(String.init)
        var lines = [name], widest = measure(name)
        if widest > available, shown > 1, pieces.count > 1 {
            var best = CGFloat.infinity
            for i in 1..<pieces.count {
                let a = pieces[..<i].joined(), b = pieces[i...].joined()
                let aw = measure(a), bw = measure(b), w = max(aw, bw)
                let penalty = b.first.map { ".·ㆍ・,)".contains($0) } == true ? available * 0.22 : 0
                let score = w + abs(aw - bw) * 0.04 + penalty
                if score < best { best = score; lines = [a, b]; widest = w }
            }
        }
        let scale = min(1, available / max(1, widest))
        if scale >= (density == .island ? 0.9 : 0.78) || reduceMotion { return (lines, scale, false, note) }
        var wrapped = [String]()
        // 긴 의미 단위도 확대 화면에서는 지나치게 압축하지 않고 다음 줄로 나눠요.
        let wrapPieces = pieces.flatMap { piece -> [String] in
            guard density == .island, measure(piece) > available / 0.9 else { return [piece] }
            var chunks = [String]()
            for char in piece {
                if let last = chunks.last, measure(last + String(char)) <= available {
                    chunks[chunks.count - 1] = last + String(char)
                } else { chunks.append(String(char)) }
            }
            return chunks
        }
        for piece in wrapPieces {
            if let last = wrapped.last, measure(last + piece) <= available {
                wrapped[wrapped.count - 1] = last + piece
            } else { wrapped.append(piece) }
        }
        let rollScale = min(1, available / max(1, wrapped.map(measure).max() ?? 1))
        return (wrapped, rollScale, wrapped.count > shown, note)
    }

    private func subtitleLines(_ label: String, width: CGFloat, size: CGFloat) -> [String] {
        func measure(_ text: String) -> CGFloat { textWidth(text, size: size, face: "SemiBold") }
        guard measure(label) > width, label.count > 3 else { return [label] }
        let chars = Array(label)
        let suffixes = ["저축은행", "구민회관앞", "공제보험", "건강검진센터", "대학교", "병원", "구청"]
        var best = CGFloat.infinity
        var lines = [label]
        for i in 2..<(chars.count - 1) {
            let a = String(chars[..<i]), b = String(chars[i...])
            let score = max(measure(a), measure(b)) - (suffixes.contains(where: { b.hasPrefix($0) }) ? width * 0.28 : 0)
            if score < best { best = score; lines = [a,b] }
        }
        return lines
    }

    private struct LabelRow {
        let text: String
        let size: CGFloat
        let scale: CGFloat
        let subtitle: Bool
        let strong: Bool
    }

    private func nameLabel(_ node: RouteDiagram.Node, width: CGFloat) -> some View {
        let layout = nameLayout(node, width: width)
        let strong = node.style == "bold" || node.style == "alert"
        let subtitle = layout.note.map { $0 != "(통과)" && $0 != "(미정차)" } ?? false
        let lineHeight = labelHeight / 2
        let mainRows = layout.lines.map { LabelRow(text: $0, size: labelFontSize, scale: layout.scale, subtitle: false, strong: strong) }
        let noteSize = labelFontSize * (subtitle ? 0.76 : 0.92)
        let notes = layout.note.map { subtitle ? subtitleLines($0, width: width, size: noteSize) : [$0] } ?? []
        let noteRows = notes.map { LabelRow(text: $0, size: noteSize,
            scale: min(1, width / max(1, textWidth($0, size: noteSize, face: "SemiBold"))),
            subtitle: subtitle, strong: true) }
        let fixed = subtitle && mainRows.count == 1
        let skip = layout.note != nil && !subtitle
        let pinned = fixed ? Array(mainRows.prefix(1)) : []
        let rolling = fixed ? noteRows : skip ? mainRows : mainRows + noteRows
        let shown = fixed || skip ? 1 : 2
        let count = rolling.count
        let roll = !reduceMotion && count > shown
        // Each actual line and one blank are a single step; the fixed main name never moves.
        let period = max(1, count + 1)
        let first = roll ? max(0, nameStep) : 0
        let rows = Array(first..<(first + (roll ? shown : min(shown, count))))
        let blank = LabelRow(text: " ", size: labelFontSize, scale: 1, subtitle: false, strong: false)
        func rowView(_ row: LabelRow) -> some View {
            Text(row.text).font(.app(row.size, row.subtitle ? .semibold : row.strong ? .heavy : (density == .island ? .semibold : .medium)))
                .foregroundColor(row.subtitle ? faint : nil)
                .lineLimit(1).fixedSize(horizontal: true, vertical: true)
                .scaleEffect(x: row.scale, y: 1)
                .frame(width: width, height: lineHeight)
        }
        return VStack(spacing: 0) {
            ForEach(pinned.indices, id: \.self) { index in rowView(pinned[index]) }
            ZStack(alignment: .top) {
                ForEach(rows, id: \.self) { row in
                    let index = roll ? row % period : row
                    rowView(index < count ? rolling[index] : blank)
                        .offset(y: CGFloat(row - first) * lineHeight)
                        .transition(.asymmetric(insertion: .offset(y: lineHeight).combined(with: .opacity),
                                                removal: .offset(y: -lineHeight).combined(with: .opacity)))
                }
            }
            .frame(width: width, height: CGFloat(shown) * lineHeight, alignment: .top)
            .clipped()
            if skip {
                ForEach(noteRows.indices, id: \.self) { index in rowView(noteRows[index]) }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: nameStep)
        .frame(width: width, height: labelHeight, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([node.name, node.subName ?? ""].filter { !$0.isEmpty }.joined(separator: " "))
    }

    private func lineEnd(slot: CGFloat, width: CGFloat) -> CGFloat {
        guard let last = diagram.nodes.lastIndex(where: { !$0.name.isEmpty }) else { return 0 }
        return min(width, slot * (CGFloat(last) + (diagram.nodes[last].right ? 1 : 0.5)))
    }

    // 생략 구간에서 끊기는 노선 선이에요. 끊긴 곳과 양 끝은 둥글게 처리해요.
    private func track(slot: CGFloat, width: CGFloat) -> Path {
        let firstVisible = diagram.nodes.firstIndex(where: { !$0.name.isEmpty }) ?? 0
        var start = diagram.nodes.first?.left == true ? 0 : slot * (CGFloat(firstVisible) + 0.5)
        let gaps = diagram.nodes.indices.filter { diagram.nodes[$0].gap }.map { slot * CGFloat($0 + 1) }
        var path = Path()
        for (from, to) in gaps.map({ ($0 - 9, $0 + 9) }) + [(lineEnd(slot: slot, width: width), width)] {
            path.addRoundedRect(in: CGRect(x: start, y: dotY - 2.5, width: max(0, from - start), height: 5),
                                cornerSize: CGSize(width: 2.5, height: 2.5))
            start = to
        }
        return path
    }

    private func waveMask(slot: CGFloat, width: CGFloat) -> some View {
        Canvas { context, _ in
            context.fill(track(slot: slot, width: width), with: .color(.white))
            // 원·알림 배지 안쪽은 선의 빛으로 덮지 않아요.
            var cut = context
            cut.blendMode = .destinationOut
            for (i, node) in diagram.nodes.enumerated() where !node.dot.isEmpty || node.alightMarker {
                let x = slot * (CGFloat(i) + 0.5)
                let diameter: CGFloat = node.alightMarker || node.dot == "turn" ? 34
                    : ["target", "alert", "arrive"].contains(node.dot) ? 19
                    : node.dot == "end" ? 16 : 13
                cut.fill(Path(CGRect(x: x - diameter / 2, y: dotY - 12, width: diameter, height: 24)), with: .color(.white))
            }
            let end = width * CGFloat(min(1, max(0, diagram.terminalGrayStart ?? 1))) + 8
            let start = width * CGFloat(diagram.passed)
            for (i, node) in diagram.nodes.enumerated() {
                let x = slot * (CGFloat(i) + 0.5)
                guard !node.passed, node.style != "skipped-stop", node.chevron.isEmpty,
                      !node.alightMarker, x > start, x < end else { continue }
                let diameter: CGFloat = node.dot == "end" ? 16 : node.dot == "stop" ? 13 : 0
                guard diameter > 0 else { continue }
                let stroke: CGFloat = node.dot == "end" ? 3.5 : 2.8
                let radius = (diameter - stroke) / 2
                context.stroke(Path(ellipseIn: CGRect(x: x - radius, y: dotY - radius, width: radius * 2, height: radius * 2)),
                               with: .color(.white), lineWidth: stroke)
            }
        }
    }

    // Live Activity는 데이터 변경 시에만 최대 2초 애니메이션을 허용합니다.
    // 웹에서 읽은 차량 위치~해당 노선 끝 범위만 사용하고, 외부 트랙 마스크로 생략 구간을 제외합니다.
    @ViewBuilder private func wave(slot: CGFloat, width: CGFloat) -> some View {
        let endOfTrack = min(width, lineEnd(slot: slot, width: width) + 8,
                             width * CGFloat(min(1, max(0, diagram.terminalGrayStart ?? 1))) + 8)
        let markerIndex = diagram.nodes.firstIndex(where: { !$0.chevron.isEmpty })
        let marker = markerIndex.map { i in slot * (CGFloat(i) + 0.5 + (diagram.nodes[i].chevron == "between" ? CGFloat(diagram.ratio) : 0)) } ?? width * CGFloat(diagram.passed)
        let start = min(endOfTrack, max(marker + 8, width * CGFloat(diagram.waveStart ?? diagram.passed)))
        let end = min(endOfTrack, max(start, width * CGFloat(diagram.waveEnd ?? 1)))
        let length = end - start
        let beam = min(96, max(30, length * 0.46))
        if length > 0, beam > 0 {
            // 갱신 ID가 바뀔 때 왼쪽에서 오른쪽으로 빛을 보냅니다.
            // iOS가 애니메이션을 건너뛰어도 전방 구간 안에 은은한 빛이 남도록 해요.
            ZStack {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white.opacity(0.18), location: 0.35),
                    .init(color: .white.opacity(0.58), location: 0.5),
                    .init(color: .white.opacity(0.18), location: 0.65),
                    .init(color: .clear, location: 1)
                ], startPoint: .leading, endPoint: .trailing)
                .frame(width: beam, height: 24)
                .offset(x: (length + beam) / 2)
                .id(tick)
                .transition(.asymmetric(insertion: .offset(x: -(length + beam), y: 0),
                                        removal: .identity))
            }
            .frame(width: length, height: 24)
            .clipped()
            .animation(.linear(duration: 2), value: tick)
            .position(x: start + length / 2, y: dotY)
            .accessibilityHidden(true)
        }
    }

    private func bubble(x: CGFloat, width: CGFloat) -> some View {
        let half: CGFloat = 40
        let center = min(max(x, half), width - half)
        return ZStack {
            Path { path in
                path.move(to: CGPoint(x: x - 3, y: bubbleHeight - 0.5))
                path.addLine(to: CGPoint(x: x + 3, y: bubbleHeight - 0.5))
                path.addLine(to: CGPoint(x: x, y: bubbleHeight + 2))
            }.fill(.white)
            Group {
                if diagram.bubble.hasSuffix(" 급행") {
                    ExpressDestinationLabel(text: diagram.bubble, size: 8, color: Color(hex: "#0F172A"), weight: .heavy)
                } else {
                    (Text(diagram.bubble).foregroundColor(Color(hex: "#0F172A"))
                        + Text(diagram.crowd.isEmpty ? "" : " " + diagram.crowd)
                            .foregroundColor(diagram.crowdColor.isEmpty ? Color(hex: "#0F172A") : Color(hex: diagram.crowdColor, shade: 0.6)))
                }
            }
                .font(.app(8, .heavy))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 4).frame(height: bubbleHeight)
                .background(.white, in: RoundedRectangle(cornerRadius: 4))
                .frame(width: half * 2)
                .position(x: center, y: bubbleHeight / 2)
        }
    }

    private var chevron: some View {
        let halo: CGFloat = density == .island ? 24 : 26
        let rim: CGFloat = density == .island ? 19 : 21
        let core: CGFloat = density == .island ? 15 : 16
        return ZStack {
            // 갱신될 때마다 밝아졌다 어두워지기를 번갈아 해요.
            Circle().fill(Color.liveRoute(diagram.line).opacity(tick % 2 == 0 ? 0.65 : 0.12))
                .frame(width: halo, height: halo)
            Circle().fill(.white).frame(width: rim, height: rim).shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            Circle().fill(Color.liveRoute(diagram.main)).frame(width: core, height: core)
            Text("›").font(.app(14, .black)).foregroundColor(.white).offset(y: -1)
        }
    }

    @ViewBuilder private func dot(_ node: RouteDiagram.Node) -> some View {
        switch node.alightMarker && diagram.boarding == true ? "alight" : node.dot {
        case "alight":
            Text("하차")
                .font(.app(9, .heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .frame(height: 18)
                .background(Color(hex: "#0F766E"), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(hex: "#8DE5D8"), lineWidth: 1))
                .fixedSize()
                .accessibilityLabel("하차 예정")
        case "target", "alert", "arrive":
            let border = node.dot == "target" ? "#F59E0B" : node.dot == "alert" ? "#EF4444" : "#0284C7"
            let fill = node.dot == "target" ? "#FEF3C7" : node.dot == "alert" ? "#FEE2E2" : "#E0F2FE"
            ZStack {
                Circle().fill(Color(hex: fill))
                Circle().strokeBorder(Color(hex: border), lineWidth: 2.5)
                alarmIcon(node.dot, size: 9)
            }.frame(width: 19, height: 19)
        case "turn":
            let kind = node.alertKind ?? (node.mark.contains("🚨") ? "alert" : node.mark.contains("🔔") ? "target" : "")
            HStack(spacing: 2) {
                Text("회차").font(.app(8, .heavy)).foregroundColor(Color(hex: "#0F172A"))
                if !kind.isEmpty { alarmIcon(kind, size: 8) }
            }
            .padding(.horizontal, 3).frame(minWidth: 26, minHeight: 18)
            .background(node.passed ? passedFill : dotFill, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(node.passed ? passedLine : Color.liveRoute(diagram.line), lineWidth: 1.8))
            .fixedSize()
        case "skipped-stop":
            ring(size: 12, width: 1.6, color: faint)
                .overlay {
                    Capsule().fill(faint)
                        .frame(width: 7.5, height: 1.5)
                        .rotationEffect(.degrees(-45))
                }
        case "end":
            ring(size: 16, width: 3.5, color: node.passed ? passedLine : Color.liveRoute(diagram.line), fill: node.passed ? passedFill : dotFill)
        case "passed":
            ring(size: 12, width: 2.5, color: passedLine, fill: passedFill)
        default:
            ring(size: 13, width: 2.8, color: Color.liveRoute(diagram.line))
        }
    }

    @ViewBuilder private func alarmIcon(_ kind: String, size: CGFloat) -> some View {
        if kind == "alert" {
            // 웹의 경고등 픽토그램과 동일한 형태를 직접 그려 SF Symbol 지원 여부와 무관하게 표시해요.
            let side = size * 1.4
            let u = side / 24
            Path { p in
                p.move(to: CGPoint(x: 10*u, y: 3*u))
                p.addLine(to: CGPoint(x: 14*u, y: 3*u))
                p.addLine(to: CGPoint(x: 19*u, y: 8*u))
                p.addLine(to: CGPoint(x: 19*u, y: 17*u))
                p.addLine(to: CGPoint(x: 5*u, y: 17*u))
                p.addLine(to: CGPoint(x: 5*u, y: 8*u))
                p.closeSubpath()
                p.move(to: CGPoint(x: 3*u, y: 21*u))
                p.addLine(to: CGPoint(x: 21*u, y: 21*u))
                p.move(to: CGPoint(x: 12*u, y: 7*u))
                p.addLine(to: CGPoint(x: 12*u, y: 11*u))
                p.move(to: CGPoint(x: 12*u, y: 14*u))
                p.addLine(to: CGPoint(x: 12*u, y: 14.2*u))
            }
            .stroke(Color(hex: "#B91C1C"), style: StrokeStyle(lineWidth: 2.1*u, lineCap: .round, lineJoin: .round))
            .frame(width: side, height: side)
            .accessibilityLabel("접근 알림")
        } else {
            Image(systemName: "bell")
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(Color(hex: kind == "arrive" ? "#0369A1" : "#925000"))
                .accessibilityLabel(kind == "arrive" ? "도착 알림" : "알림 정류장")
        }
    }

    private func ring(size: CGFloat, width: CGFloat, color: Color, fill: Color = dotFill) -> some View {
        Circle().fill(fill).overlay(Circle().strokeBorder(color, lineWidth: width)).frame(width: size, height: size)
    }

    private func gap(_ count: String) -> some View {
        // 생략한 정류장 수는 정류장 이름과 겹치지 않게 선이 끊긴 자리에 놓아요.
        ZStack {
            if count.isEmpty {
                HStack(spacing: 2.5) {
                    ForEach(0..<3) { _ in Circle().fill(faint).frame(width: 3, height: 3) }
                }
            } else {
                Text(count).font(.app(7.5, .heavy)).foregroundColor(.white)
                    .padding(.horizontal, 2.5).padding(.vertical, 1.5)
                    .background(passedLine, in: Capsule())
                    .fixedSize()
            }
        }
    }
}

// 노선도 아래 한 줄: 지금 상태와 목표 정류장, 환승 안내를 3초마다 차례로 보여줘요.
// 환승 안내가 길면 3초 칸마다 1초~2초에 한 번 왼쪽으로 흘려 끝까지 보여준 뒤 처음으로 돌아가요.
struct StatusRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var status, target: String
    var diagram: RouteDiagram
    var compact = false // 펼친 아일랜드는 위아래 여백을 줄여요.
    var rotation = 0
    var slid = false
    var nameStep = 0
    var transfer = ""
    var transferMark = TransferMark()
    private var fontSize: CGFloat { compact ? 10 : 10.5 }

    @ViewBuilder private func badges(_ items: [RouteDiagram.Transfer]?) -> some View {
        let side: CGFloat = compact ? 12 : 13
        ForEach(Array((items ?? []).enumerated()), id: \.offset) { _, mark in
            Text(mark.name)
                .font(.app(compact ? 8 : 9, .bold))
                .foregroundColor(Color(hex: mark.ink))
                .padding(.horizontal, 2)
                .frame(minWidth: side, minHeight: side)
                .background(Color(hex: mark.color), in: Capsule())
                .fixedSize()
        }
    }

    private var parts: (name: String, tail: String) {
        var name = diagram.statusName ?? status, tail = diagram.statusTail ?? ""
        if diagram.statusName == nil {
            for end in ["으로 이동 중", "로 이동 중", "에 정차 중", "에서 출발 전"] where status.hasSuffix(end) {
                name = String(status.dropLast(end.count))
                tail = end
                break
            }
        }
        return (name, tail)
    }

    private var oneLine: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                Text(parts.name)
                badges(diagram.statusTransfers)
                if !parts.tail.isEmpty { Text(parts.tail) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Text(target)
                badges(diagram.targetTransfers)
                if !target.isEmpty { Text(action).padding(.leading, 2) }
            }
        }
    }

    private func oneAtATime(showTarget: Bool) -> some View {
        HStack(spacing: 2) {
            if showTarget {
                Text(target).truncationMode(.middle).minimumScaleFactor(0.7)
                badges(diagram.targetTransfers)
                Text(action).padding(.leading, 2).fixedSize()
            } else {
                Text(parts.name).truncationMode(.middle).minimumScaleFactor(0.7)
                badges(diagram.statusTransfers)
                if !parts.tail.isEmpty { Text(parts.tail).fixedSize() }
            }
        }
    }

    private var transferLabel: Text {
        // 이번 차량의 시간과 남은 정거장만 강조하고, 다음 차량 정보는 흰색 그대로 둬요.
        var styled = AttributedString()
        var highlighted = false
        for (index, part) in transfer.components(separatedBy: " · ").enumerated() {
            if index > 0 { styled += AttributedString(" · ") }
            var segment = AttributedString(part)
            if !highlighted,
               part.range(of: "^(곧 도착|[0-9]+분)( [0-9]+전)?$", options: .regularExpression) != nil {
                if let time = part.range(of: "^(곧 도착|[0-9]+분)", options: .regularExpression),
                   let range = segment.range(of: String(part[time])) {
                    segment[range].foregroundColor = .liveETA
                }
                if let stop = part.range(of: "[0-9]+전$", options: .regularExpression),
                   let count = Int(part[stop].dropLast()), let range = segment.range(of: String(part[stop])) {
                    segment[range].foregroundColor = Color(hex: count < 3 ? "#FF6B5E" : "#FFAA4C")
                }
                highlighted = true
            }
            styled += segment
        }
        if let range = styled.range(of: "환승 시간 부족") { styled[range].foregroundColor = Color(hex: "#FFAA4C") }
        if !transferMark.line.isEmpty, !transferMark.color.isEmpty, let range = styled.range(of: transferMark.line) {
            styled[range].foregroundColor = Color.liveRoute(transferMark.color)
        }
        return Text(styled)
    }

    private func measure(_ text: String) -> CGFloat { textWidth(text, size: fontSize, face: "Bold") }

    private func badgesWidth(_ items: [RouteDiagram.Transfer]?) -> CGFloat {
        (items ?? []).reduce(0) { sum, mark in
            sum + 2 + max(compact ? 12 : 13, textWidth(mark.name, size: compact ? 8 : 9, face: "Bold") + 4)
        }
    }

    private var oneLineWidth: CGFloat {
        let status = measure(parts.name) + badgesWidth(diagram.statusTransfers) + measure(parts.tail) + 2
        let goal = target.isEmpty ? 0 : measure(target) + badgesWidth(diagram.targetTransfers) + measure(action) + 4
        return status + 10 + goal + 2
    }

    private func transferOffsets(_ width: CGFloat) -> [CGFloat] {
        if transfer.isEmpty { return [] }
        let overflow = measure(transfer) + 2 - width
        if overflow <= 0 { return [0] }
        let steps = Int(ceil(overflow / max(1, width * 0.55)))
        return (0...steps).map { overflow * CGFloat($0) / CGFloat(steps) }
    }

    private func pages(_ width: CGFloat) -> some View {
        let split = !target.isEmpty && oneLineWidth > width
        let statusPages = split ? 2 : 1
        let offsets = transferOffsets(width)
        let transferPages = offsets.isEmpty ? 0 : max(1, offsets.count - 1)
        let page = max(0, rotation) % (statusPages + transferPages)
        let fade = AnyTransition.opacity.animation(.easeInOut(duration: 0.3))
        return ZStack {
            if page >= statusPages {
                transferLabel.fixedSize()
                    .offset(x: -offsets[min(page - statusPages + (slid ? 1 : 0), offsets.count - 1)])
                    .animation(slid && !reduceMotion ? .easeInOut(duration: 1) : nil, value: slid)
                    .frame(width: width, alignment: offsets.count > 1 ? .leading : .center)
                    .transition(fade)
            } else if split {
                oneAtATime(showTarget: page == 1).id(page).frame(width: width).transition(fade)
            } else {
                oneLine.minimumScaleFactor(0.9).frame(width: width).transition(fade)
            }
        }
    }

    private var action: String { diagram.boarding == true ? "승차" : "하차" }

    var body: some View {
        GeometryReader { geometry in
            pages(geometry.size.width)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .font(.app(fontSize, .bold)).foregroundColor(.white)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: compact ? 16 : 19)
        // 검은 바탕에서도 보이는 밝은 회색에, 위쪽 테두리를 밝게 해 유리처럼 보이게 해요.
        .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
    }
}

