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
        (name: "board", title: "승차 알림", icon: "figure.wave"),
        (name: "route", title: "하차 알림", icon: "bus.fill"),
        (name: "metro", title: "지하철", icon: "tram.fill"),
        (name: "settings", title: "설정", icon: "gearshape.fill")
    ]
    @ObservedObject var nav: Nav

    func makeCoordinator() -> Coordinator { Coordinator(nav) }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.items = Self.tabs.enumerated().map { index, tab in
            let item = UITabBarItem(title: tab.title, image: UIImage(systemName: tab.icon), tag: index)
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
