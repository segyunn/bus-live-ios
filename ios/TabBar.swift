import SwiftUI
import WebKit

final class Nav: ObservableObject {
    @Published var tab = "route"
    @Published var covered = true
    @Published var canGoBack = false
    @Published var canReset = false
    weak var web: WKWebView?
    private let selection = UISelectionFeedbackGenerator()

    func select(_ name: String) {
        selection.selectionChanged()
        tab = name
        web?.evaluateJavaScript("window.__busTab && window.__busTab('\(name)')")
    }

    func reset() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        web?.evaluateJavaScript("window.appReset && window.appReset()")
    }

    func back() {
        guard canGoBack else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        web?.evaluateJavaScript("window.__busBack && window.__busBack()")
    }
}

// 따로 만든 모양이 아니라 아이폰의 탭 막대라서, iOS 26부터는 유리 렌즈를 끌어 옮길 수 있어요.
struct GlassTabBar: UIViewRepresentable {
    static let tabs = [
        (name: "nav", title: "길찾기", icon: "location.north.circle.fill"),
        (name: "board", title: "승차 알림", icon: "board.custom"),
        (name: "route", title: "하차 알림", icon: "stop.custom"),
        (name: "metro", title: "지하철", icon: "tram.fill"),
        (name: "settings", title: "설정", icon: "gearshape.fill")
    ]
    @ObservedObject var nav: Nav

    // 웹과 같은 열차+알림 종 모양을 템플릿 이미지로 그려 시스템 선택 색을 유지합니다.
    private static func boardIcon() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 25, height: 25)).image { ctx in
            let c = ctx.cgContext
            c.setStrokeColor(UIColor.black.cgColor)
            c.setFillColor(UIColor.black.cgColor)
            c.setLineWidth(2.2)
            c.setLineCap(.round)
            c.addPath(UIBezierPath(roundedRect: CGRect(x: 4, y: 3, width: 13, height: 15), cornerRadius: 3).cgPath)
            c.strokePath()
            c.move(to: CGPoint(x: 4, y: 11)); c.addLine(to: CGPoint(x: 17, y: 11))
            c.move(to: CGPoint(x: 10.5, y: 3)); c.addLine(to: CGPoint(x: 10.5, y: 11)); c.strokePath()
            for x in [5.7, 11.7] { c.fillEllipse(in: CGRect(x: x, y: 17.7, width: 3.6, height: 3.6)) }
            let bell = UIBezierPath()
            bell.move(to: CGPoint(x: 19.5, y: 6.5))
            bell.addQuadCurve(to: CGPoint(x: 22.5, y: 9.5), controlPoint: CGPoint(x: 22.5, y: 6.5))
            bell.addLine(to: CGPoint(x: 22.5, y: 12)); bell.addLine(to: CGPoint(x: 23.5, y: 13.5))
            bell.addLine(to: CGPoint(x: 15.5, y: 13.5)); bell.addLine(to: CGPoint(x: 16.5, y: 12))
            bell.addLine(to: CGPoint(x: 16.5, y: 9.5))
            bell.addQuadCurve(to: CGPoint(x: 19.5, y: 6.5), controlPoint: CGPoint(x: 16.5, y: 6.5))
            bell.close(); bell.fill()
            c.fillEllipse(in: CGRect(x: 18.3, y: 16.5, width: 2.4, height: 2))
        }.withRenderingMode(.alwaysTemplate)
    }

    private static func alightIcon() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 25, height: 25)).image { ctx in
            let c = ctx.cgContext
            c.setStrokeColor(UIColor.black.cgColor)
            c.setLineWidth(2)
            c.strokeEllipse(in: CGRect(x: 2.5, y: 2.5, width: 20, height: 20))
            let label = "STOP" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 5.8, weight: .heavy),
                .foregroundColor: UIColor.black
            ]
            let size = label.size(withAttributes: attributes)
            label.draw(at: CGPoint(x: (25-size.width)/2, y: (25-size.height)/2), withAttributes: attributes)
        }.withRenderingMode(.alwaysTemplate)
    }

    func makeCoordinator() -> Coordinator { Coordinator(nav) }

    private static func matchedSymbol(_ name: String) -> UIImage? {
        guard let symbol = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)) else { return nil }
        let canvas = CGSize(width: 25, height: 25)
        let scale = min(22 / symbol.size.width, 22 / symbol.size.height)
        let width = symbol.size.width * scale, height = symbol.size.height * scale
        return UIGraphicsImageRenderer(size: canvas).image { _ in
            symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: CGRect(x: (25-width)/2, y: (25-height)/2, width: width, height: height))
        }.withRenderingMode(.alwaysTemplate)
    }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        // 선택 탭에만 LivBus 청록색을 적용하고 시스템 유리 효과는 그대로 둡니다.
        bar.tintColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 45/255, green: 212/255, blue: 191/255, alpha: 1)
                : UIColor(red: 15/255, green: 118/255, blue: 110/255, alpha: 1)
        }
        bar.items = Self.tabs.enumerated().map { index, tab in
            let item = UITabBarItem(title: tab.title, image: tab.name == "board" ? Self.boardIcon() : tab.name == "route" ? Self.alightIcon() : Self.matchedSymbol(tab.icon), tag: index)
            if let font = UIFont(name: "Pretendard-SemiBold", size: 10) {
                item.setTitleTextAttributes([.font: font], for: .normal)
                item.setTitleTextAttributes([.font: font], for: .selected)
            }
            return item
        }
        bar.delegate = context.coordinator
        return bar
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        guard let index = Self.tabs.firstIndex(where: { $0.name == nav.tab }), bar.selectedItem?.tag != index else { return }
        bar.selectedItem = bar.items?[index]
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        let nav: Nav
        init(_ nav: Nav) { self.nav = nav }
        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            nav.select(GlassTabBar.tabs[item.tag].name)
        }
    }
}

struct GlassCircleButton: View {
    let icon, label: String
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, *) {
            button.glassEffect(.regular.interactive(), in: Circle())
        } else {
            button.background(.ultraThinMaterial, in: Circle())
        }
    }

    private var button: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
