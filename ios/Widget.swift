import ActivityKit
import Foundation
import SwiftUI
import WidgetKit

@main struct BusWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Trip.self) { context in
            LockActivityCard(header: header(context), diagram: context.state.diagram, tick: context.state.tick,
                             status: context.state.status, target: context.state.target)
            // 투명에 가까운 색을 주면 iOS 26부터 시스템 유리 효과가 보여요.
            .activityBackgroundTint(.black.opacity(0.5))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // 번호와 남은 정류장 수는 카메라 양옆에 올려 크게 써요.
                DynamicIslandExpandedRegion(.leading) {
                    IslandLayout.headline(
                        HStack(spacing: 4) {
                            Image(systemName: "bus.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color(hex: context.state.diagram.line))
                                .accessibilityHidden(true)
                            RouteNumber(number: context.attributes.number, color: Color(hex: context.state.diagram.line),
                                        size: IslandLayout.numberSize)
                        }, edge: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandLayout.headline(count(context, size: IslandLayout.countSize), edge: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedIslandDetails(endpoints: context.attributes.endpoints, detail: detail(context),
                                          status: context.state.status, target: context.state.target,
                                          diagram: context.state.diagram, tick: context.state.tick)
                        .padding(.top, IslandLayout.detailsTopInset)
                }
            } compactLeading: {
                CompactBusInformation(number: context.attributes.number, count: compactCount(context),
                                      color: Color(hex: context.state.diagram.line), alternate: false)
            } compactTrailing: {
                CompactIslandLabel(text: compactCount(context), color: countColor(context))
            } minimal: {
                CompactBusInformation(number: nil, count: compactCount(context),
                                      color: Color(hex: context.state.diagram.line), alternate: context.state.alternate == true,
                                      countColor: countColor(context))
            }
            .contentMargins(.top, IslandLayout.topMargin, for: .expanded)
            .keylineTint(Color(hex: context.state.diagram.line))
        }
    }
    private func header(_ context: ActivityViewContext<Trip>) -> RouteHeader {
        let count = count(context)
        return RouteHeader(number: context.attributes.number, endpoints: context.attributes.endpoints,
                           highlight: count.highlight, rest: count.rest, detail: detail(context),
                           numberColor: Color(hex: context.state.diagram.line))
    }
    private func count(_ context: ActivityViewContext<Trip>, size: CGFloat = 30) -> StopCount {
        let left = context.state.left
        if isStale(context) && left == 1 { return StopCount(highlight: "1개", rest: " 전", size: size) }
        return StopCount(highlight: left == 0 ? "도착" : left == 1 ? "곧 도착" : "\(left)개", rest: left <= 1 ? "" : " 전", size: size)
    }
    private func compactCount(_ context: ActivityViewContext<Trip>) -> String {
        isStale(context) ? "\(context.state.left)개" : context.state.compact
    }
    private func countColor(_ context: ActivityViewContext<Trip>) -> Color {
        !isStale(context) && context.state.left <= 1 ? Color(hex: "#FF6B5E") : .white
    }
    private func isStale(_ context: ActivityViewContext<Trip>) -> Bool {
        context.state.left > 0 && (context.isStale || context.state.stale == true)
    }
    // 1개 전부터는 시간 없이 "곧 도착"만 보여줘요.
    private func detail(_ context: ActivityViewContext<Trip>) -> String {
        let state = context.state
        if isStale(context) {
            guard let at = state.checkedAt else { return "마지막 확인 정보" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ko_KR")
            formatter.dateFormat = "HH:mm:ss"
            return "마지막 확인 \(formatter.string(from: at))"
        }
        if state.left <= 1 { return "" }
        return state.eta.isEmpty ? "시간 정보 없음" : state.eta
    }
}

private struct CompactBusInformation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var number: String?
    var count: String
    var color: Color
    var alternate: Bool
    var countColor = Color.white

    var body: some View {
        ZStack {
            if alternate {
                CompactIslandLabel(text: count, color: countColor, narrow: true)
                    .transition(.opacity)
            } else if let number {
                HStack(spacing: 4) {
                    Image(systemName: "bus.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(color)
                    CompactIslandLabel(text: number, color: color)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(number)번 버스")
                .transition(.opacity)
            } else {
                Image(systemName: "bus.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(color)
                    .accessibilityLabel("버스")
                    .transition(.opacity)
            }
        }
        .lineLimit(1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: alternate)
    }
}
