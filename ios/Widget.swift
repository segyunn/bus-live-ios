import ActivityKit
import Foundation
import SwiftUI
import WidgetKit

@main struct LivBusWidgets: WidgetBundle {
    var body: some Widget {
        LivBusStatusWidget()
        FavoriteArrivalWidget()
    }
}

struct LivBusStatusWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Trip.self) { context in
            LockActivityCard(header: header(context), diagram: context.state.diagram, tick: context.state.tick,
                             status: context.state.status, target: context.state.diagram.displayTarget ?? context.state.target,
                             allowWave: !isStale(context), rotation: rotation(context), slid: context.state.slid == true, nameStep: context.state.nameStep ?? 0, transfer: transferText(context), transferMark: transferMark(context))
            // 투명에 가까운 색을 주면 iOS 26부터 시스템 유리 효과가 보여요.
            .activityBackgroundTint(.black.opacity(0.5))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // 번호와 남은 정류장 수는 카메라 양옆에 올려 크게 써요.
                DynamicIslandExpandedRegion(.leading) {
                    IslandLayout.headline(
                        HStack(spacing: 4) {
                            Image(systemName: context.displayTrip.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color.liveRoute(context.state.diagram.line))
                                .fixedSize()
                                .accessibilityHidden(true)
                            RouteNumber(number: context.displayTrip.number, color: Color.liveRoute(context.state.diagram.line),
                                        size: IslandLayout.routeSize(context.displayTrip.number, rail: context.displayTrip.rail == true),
                                        unit: context.displayTrip.unit, fitScale: context.displayTrip.rail == true ? 0.35 : 0.6)
                                .layoutPriority(context.displayTrip.rail == true ? 1 : 0)
                        }, edge: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandLayout.headline(count(context, size: IslandLayout.countSize), edge: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedIslandDetails(endpoints: context.displayTrip.endpoints, detail: detail(context),
                                          status: context.state.status, target: context.state.diagram.displayTarget ?? context.state.target,
                                          diagram: context.state.diagram, tick: context.state.tick, allowWave: !isStale(context),
                                          rotation: rotation(context), slid: context.state.slid == true, nameStep: context.state.nameStep ?? 0, transfer: transferText(context), transferMark: transferMark(context), rail: context.displayTrip.rail == true)
                        .padding(.top, IslandLayout.detailsTopInset)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: context.displayTrip.icon)
                        .font(.system(size: 14, weight: .semibold))
                    if compactShowsDestination(context) && compactLeadingName(context).hasSuffix(" 급행") {
                        ExpressDestinationLabel(text: compactLeadingName(context), size: 14, weight: .heavy)
                    } else {
                        Text(compactLeadingName(context))
                            .foregroundColor(compactShowsDestination(context) ? .white : Color.liveRoute(context.state.diagram.line))
                            .font(.app(15, .heavy))
                            .lineLimit(1).minimumScaleFactor(0.55)
                    }
                }
                .foregroundColor(Color.liveRoute(context.state.diagram.line))
            } compactTrailing: {
                CompactIslandLabel(text: compactRight(context).text, color: compactRight(context).color)
            } minimal: {
                compactSingle(context)
            }
            .contentMargins(.top, IslandLayout.topMargin, for: .expanded)
            .keylineTint(Color.liveRoute(context.state.diagram.line))
        }
    }
    private func header(_ context: ActivityViewContext<Trip>) -> RouteHeader {
        let count = count(context)
        return RouteHeader(number: context.displayTrip.number, endpoints: context.displayTrip.endpoints,
                           highlight: count.highlight, rest: count.rest, detail: detail(context),
                           numberColor: Color.liveRoute(context.state.diagram.line), unit: context.displayTrip.unit,
                           guidance: context.state.diagram.guidance ?? "", countTint: count.tint)
    }
    private func rotation(_ context: ActivityViewContext<Trip>) -> Int {
        context.state.rotation ?? (context.state.alternate == true ? 1 : 0)
    }
    private func transferText(_ context: ActivityViewContext<Trip>) -> String {
        guard let text = context.state.transfer, !text.isEmpty else { return "" }
        if isStale(context) { return text }
        let now = Date()
        let all = context.state.transferAt ?? []
        let coming = Array(all.enumerated().filter { $0.element > now }.prefix(2))
        if coming.isEmpty { return text }
        let stops = context.state.transferStops ?? []
        let times = coming.enumerated().map { order, item -> String in
            let minutes = Int(item.element.timeIntervalSince(now)) / 60
            var value = (order == 0 ? "" : "다음 ") + (minutes < 1 ? "곧 도착" : "\(minutes)분")
            if item.offset < stops.count, stops[item.offset] > 0 { value += " \(stops[item.offset])전" }
            return value
        }
        // 첫 열차가 이미 지나갔으면 예전의 부족 표시는 쓰지 않아요.
        let short = context.state.transferShort == true && coming.first?.offset == 0
        return ((short ? ["환승 시간 부족", text] : [text]) + times).joined(separator: " · ")
    }
    private func transferMark(_ context: ActivityViewContext<Trip>) -> TransferMark {
        TransferMark(line: context.state.transferLine ?? "", color: context.state.transferColor ?? "")
    }
    private func soon(_ context: ActivityViewContext<Trip>) -> Bool {
        context.state.left == 1 && !isStale(context) &&
            remainingSeconds(context).map { $0 <= 120 } == true
    }
    private func remainingSeconds(_ context: ActivityViewContext<Trip>) -> Int? {
        guard let deadline = context.state.etaSampleAt else { return nil }
        return max(0, Int(ceil(deadline.timeIntervalSinceNow)))
    }
    private func minutes(_ context: ActivityViewContext<Trip>) -> String? {
        guard !isStale(context), let seconds = remainingSeconds(context), seconds > 0 else { return nil }
        return "\(max(1, seconds / 60))분"
    }
    private func door(_ context: ActivityViewContext<Trip>) -> String? {
        guard !isStale(context), context.displayTrip.rail == true, context.state.boarding == false,
              (1...3).contains(context.state.left), let side = context.state.doorSide,
              side == "왼쪽" || side == "오른쪽" else { return nil }
        return side
    }
    private func rotationValues(_ context: ActivityViewContext<Trip>) -> [(text: String, color: Color)] {
        var values: [(text: String, color: Color)] = [("\(context.state.left)개", .white)]
        if let minute = minutes(context) { values.append((minute, Color.liveETA)) }
        if let side = door(context) { values.append((side, .white)) }
        return values
    }
    private func displayValue(_ context: ActivityViewContext<Trip>) -> (text: String, color: Color) {
        if context.state.left == 0 { return ("도착", Color(hex: "#FF6B5E")) }
        if soon(context) { return ("곧 도착", Color(hex: "#FF6B5E")) }
        let values = rotationValues(context)
        return values[(context.state.compactPhase ?? 0) % values.count]
    }
    private func count(_ context: ActivityViewContext<Trip>, size: CGFloat = 30) -> StopCount {
        let left = context.state.left
        let arriving = soon(context)
        return StopCount(highlight: left == 0 ? "도착" : arriving ? "곧 도착" : "\(left)개", rest: left > 0 && !arriving ? " 전" : "", size: size, tint: Color(hex: left > 3 ? "#FFAA4C" : "#FF6B5E"))
    }
    // 일반 접힘(좌우가 모두 보일 때)에서만 지하철 승차 열차의 실제 행선지를 교대해요.
    private func compactShowsDestination(_ context: ActivityViewContext<Trip>) -> Bool {
        let trip = context.displayTrip
        let destination = trip.endpoints.trimmingCharacters(in: .whitespacesAndNewlines)
        return trip.rail == true && context.state.boarding == true &&
            (destination.hasSuffix(" 행") || destination.hasSuffix(" 급행") || destination == "내선순환" || destination == "외선순환") &&
            (context.state.compactPhase ?? 0) % 2 == 1
    }
    private func compactLeadingName(_ context: ActivityViewContext<Trip>) -> String {
        compactShowsDestination(context) ? context.displayTrip.endpoints.trimmingCharacters(in: .whitespacesAndNewlines) : context.displayTrip.shortNumber
    }
    private func compactRight(_ context: ActivityViewContext<Trip>) -> (text: String, color: Color) {
        // 양쪽이 보이는 접힘에서만 곧 도착과 확인된 하차 문 방향을 교대해요.
        if soon(context), let side = door(context), (context.state.compactPhase ?? 0) % 2 == 1 {
            return (side, .white)
        }
        return displayValue(context)
    }
    @ViewBuilder private func compactSingle(_ context: ActivityViewContext<Trip>) -> some View {
        let values = rotationValues(context)
        let phase = (context.state.compactPhase ?? 0) % (values.count + 1)
        if context.state.left == 0 {
            CompactIslandLabel(text: "도착", color: Color(hex: "#FF6B5E"), narrow: true)
        } else if soon(context) {
            CompactIslandLabel(text: "곧 도착", color: Color(hex: "#FF6B5E"), narrow: true)
        } else if phase == 0 {
            Image(systemName: context.displayTrip.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Color.liveRoute(context.state.diagram.line))
        } else {
            let value = values[phase - 1]
            CompactIslandLabel(text: value.text, color: value.color, narrow: true)
        }
    }
    private func countColor(_ context: ActivityViewContext<Trip>) -> Color {
        displayValue(context).color
    }
    private func isStale(_ context: ActivityViewContext<Trip>) -> Bool {
        context.state.left > 0 && (context.isStale || context.state.stale == true)
    }
    // 내리는 문/빠른 하차·환승은 시간 왼쪽에 별도로 표시해요.
    private func detail(_ context: ActivityViewContext<Trip>) -> String {
        let state = context.state
        if isStale(context) || soon(context) { return "" }
        if context.displayTrip.rail == true, state.left > 0 {
            if let minute = minutes(context) { return "\(minute) 후 도착" }
            // 초 단위 값이 없을 때만 웹에서 받은 문자열을 사용해요.
        }
        if state.left <= 1 { return "" }
        return state.eta.isEmpty ? "시간 정보 없음" : state.eta
    }
}

private extension Trip {
    var icon: String { rail == true ? "tram.fill" : "bus.fill" }
    var unit: String { rail == true ? "" : "번" }
    // 접힌 아일랜드는 좁아서 긴 노선 이름은 「선」을 빼요. (수인분당선 → 수인분당, 인천 1호선 → 인천1)
    var shortNumber: String {
        guard rail == true, number.count > 4 else { return number }
        return number.replacingOccurrences(of: "호선", with: "").replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "선", with: "")
    }
}

private struct CompactBusInformation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var number: String?
    var count: String
    var color: Color
    var alternate: Bool
    var countColor = Color.white
    var rail = false

    private var icon: String { rail ? "tram.fill" : "bus.fill" }

    var body: some View {
        ZStack {
            if alternate {
                CompactIslandLabel(text: count, color: countColor, narrow: true)
                    .transition(.opacity)
            } else if let number {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(color)
                    CompactIslandLabel(text: number, color: color)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(rail ? "\(number) 지하철" : "\(number)번 버스")
                .transition(.opacity)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(color)
                    .accessibilityLabel(rail ? "지하철" : "버스")
                    .transition(.opacity)
            }
        }
        .lineLimit(1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: alternate)
    }
}

private extension ActivityViewContext where Attributes == Trip {
    var displayTrip: Trip {
        Trip(number: state.routeNumber ?? attributes.number,
             endpoints: state.routeEndpoints ?? attributes.endpoints,
             rail: state.routeRail ?? attributes.rail)
    }
}
