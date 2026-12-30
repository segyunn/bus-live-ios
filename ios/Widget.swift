import ActivityKit
import Foundation
import SwiftUI
import WidgetKit

@main struct BusWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Trip.self) { context in
            LockActivityCard(header: header(context), diagram: context.state.diagram, tick: context.state.tick,
                             status: context.state.status, target: context.state.diagram.displayTarget ?? context.state.target,
                             allowWave: !isStale(context), alternate: context.state.alternate == true)
            // 투명에 가까운 색을 주면 iOS 26부터 시스템 유리 효과가 보여요.
            .activityBackgroundTint(.black.opacity(0.5))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // 번호와 남은 정류장 수는 카메라 양옆에 올려 크게 써요.
                DynamicIslandExpandedRegion(.leading) {
                    IslandLayout.headline(
                        HStack(spacing: 4) {
                            Image(systemName: context.attributes.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color(hex: context.state.diagram.line))
                                .fixedSize()
                                .accessibilityHidden(true)
                            RouteNumber(number: context.attributes.number, color: Color(hex: context.state.diagram.line),
                                        size: IslandLayout.routeSize(context.attributes.number, rail: context.attributes.rail == true),
                                        unit: context.attributes.unit, fitScale: context.attributes.rail == true ? 0.35 : 0.6)
                                .layoutPriority(context.attributes.rail == true ? 1 : 0)
                        }, edge: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandLayout.headline(count(context, size: IslandLayout.countSize), edge: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedIslandDetails(endpoints: context.attributes.endpoints, detail: detail(context),
                                          status: context.state.status, target: context.state.diagram.displayTarget ?? context.state.target,
                                          diagram: context.state.diagram, tick: context.state.tick, allowWave: !isStale(context),
                                          alternate: context.state.alternate == true)
                        .padding(.top, IslandLayout.detailsTopInset)
                }
            } compactLeading: {
                CompactBusInformation(number: context.attributes.shortNumber, count: compactCount(context),
                                      color: Color(hex: context.state.diagram.line), alternate: false,
                                      rail: context.attributes.rail == true)
            } compactTrailing: {
                let side = compactDoorSide(context)
                CompactIslandLabel(text: side ?? compactCount(context), color: side == nil ? countColor(context) : .white)
                    .accessibilityLabel(side.map { "내리는 문 " + $0 } ?? compactCount(context))
            } minimal: {
                CompactBusInformation(number: nil, count: compactCount(context),
                                      color: Color(hex: context.state.diagram.line), alternate: context.state.alternate == true,
                                      countColor: countColor(context), rail: context.attributes.rail == true)
            }
            .contentMargins(.top, IslandLayout.topMargin, for: .expanded)
            .keylineTint(Color(hex: context.state.diagram.line))
        }
    }
    private func header(_ context: ActivityViewContext<Trip>) -> RouteHeader {
        let count = count(context)
        return RouteHeader(number: context.attributes.number, endpoints: context.attributes.endpoints,
                           highlight: count.highlight, rest: count.rest, detail: detail(context),
                           numberColor: Color(hex: context.state.diagram.line), unit: context.attributes.unit)
    }
    private func count(_ context: ActivityViewContext<Trip>, size: CGFloat = 30) -> StopCount {
        let left = context.state.left
        if isStale(context) && left == 1 { return StopCount(highlight: "1개", rest: " 전", size: size) }
        return StopCount(highlight: left == 0 ? "도착" : left == 1 ? "곧 도착" : "\(left)개", rest: left <= 1 ? "" : " 전", size: size)
    }
    private func compactCount(_ context: ActivityViewContext<Trip>) -> String {
        isStale(context) ? "\(context.state.left)개" : context.state.compact
    }
    // 기존 3초 alternate 타이머를 이용해 오른쪽 칸만 번갈아 표시해요.
    private func compactDoorSide(_ context: ActivityViewContext<Trip>) -> String? {
        let state = context.state
        guard context.attributes.rail == true, state.diagram.boarding == false,
              state.left == 1, state.alternate == true, !isStale(context),
              let side = state.doorSide, side == "왼쪽" || side == "오른쪽" else { return nil }
        return side
    }
    private func countColor(_ context: ActivityViewContext<Trip>) -> Color {
        !isStale(context) && context.state.left <= 1 ? Color(hex: "#FF6B5E") : .white
    }
    private func isStale(_ context: ActivityViewContext<Trip>) -> Bool {
        context.state.left > 0 && (context.isStale || context.state.stale == true)
    }
    // 1개 전부터는 남은 시간 대신 확인된 내리는 문 방향을 보여줘요.
    private func detail(_ context: ActivityViewContext<Trip>) -> String {
        let state = context.state
        if isStale(context) {
            guard let at = state.checkedAt else { return "마지막 확인 정보" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ko_KR")
            formatter.dateFormat = "HH:mm:ss"
            return "마지막 확인 \(formatter.string(from: at))"
        }
        if state.left <= 1 {
            if context.attributes.rail == true, state.diagram.boarding == false,
               let side = state.doorSide, side == "왼쪽" || side == "오른쪽" {
                return "내리는 문 " + side
            }
            return ""
        }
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
