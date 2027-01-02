import ActivityKit
import AppIntents
import AVFoundation
import CoreLocation
import CoreMotion
import Dispatch
import SwiftUI
import UserNotifications
import WebKit

struct LivBusHomeIntent: AppIntent {
    static var title: LocalizedStringResource = "집으로 길 찾기"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("home", forKey: "livbus.pendingCommute")
        NotificationCenter.default.post(name: Notification.Name("LivBusCommute"), object: nil)
        return .result()
    }
}
struct LivBusWorkIntent: AppIntent {
    static var title: LocalizedStringResource = "회사로 길 찾기"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("work", forKey: "livbus.pendingCommute")
        NotificationCenter.default.post(name: Notification.Name("LivBusCommute"), object: nil)
        return .result()
    }
}
struct LivBusShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LivBusHomeIntent(), phrases: ["\(.applicationName)에서 집으로 길 찾기"], shortTitle: "집으로", systemImageName: "house")
        AppShortcut(intent: LivBusWorkIntent(), phrases: ["\(.applicationName)에서 회사로 길 찾기"], shortTitle: "회사로", systemImageName: "building.2")
    }
}
@main struct LivBusApp: App {
    var body: some Scene { WindowGroup { Root() } }
}

struct Root: View {
    @StateObject private var nav = Nav()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack(alignment: .bottom) {
            BusWeb(nav: nav).ignoresSafeArea(edges: .bottom)
            if !nav.covered {
                GlassTabBar(nav: nav)
                    .frame(height: 70)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .overlay(alignment: .topLeading) {
            if nav.canGoBack {
                GlassCircleButton(icon: "chevron.left", label: "이전 화면") { nav.back() }
                    .padding(.leading, 12).padding(.top, 16)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if nav.canReset {
                GlassCircleButton(icon: "arrow.triangle.2.circlepath", label: "초기화") { nav.reset() }
                    .padding(.trailing, 12).padding(.top, 16)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88), value: nav.covered)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: nav.canGoBack)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: nav.canReset)
    }
}

struct BusWeb: UIViewRepresentable {
    static let host = "chltmddbsbus.vercel.app"
    let nav: Nav
    func makeCoordinator() -> Bridge { Bridge(nav) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "livBus")
        // 화면이 안 보일 때도 웹 화면이 버스·열차 정보를 계속 받게 해요.
        config.preferences.inactiveSchedulingPolicy = .none
        config.userContentController.addUserScript(WKUserScript(source: Bundle.main.url(forResource: "bridge", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        // 어느 설치 파일이 깔렸는지 화면에서 바로 보이게 버전을 넘겨요.
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        config.userContentController.addUserScript(WKUserScript(source: "window.__busShowVersion && window.__busShowVersion('\(version)')", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        let swipe = UIScreenEdgePanGestureRecognizer(target: context.coordinator, action: #selector(Bridge.swipeBack(_:)))
        swipe.edges = .left
        swipe.delegate = context.coordinator
        web.addGestureRecognizer(swipe)
        context.coordinator.web = web
        web.uiDelegate = context.coordinator
        web.navigationDelegate = context.coordinator
        nav.web = web
        web.load(URLRequest(url: URL(string: "https://\(Self.host)/")!))
        #if targetEnvironment(simulator)
        // 가상 아이폰에서 화면별 사진을 찍을 때만 써요.
        if let demo = ProcessInfo.processInfo.environment["BUS_DEMO"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { web.evaluateJavaScript(demo) }
        }
        #endif
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Bridge) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "livBus")
    }

    final class Bridge: NSObject, WKScriptMessageHandler, CLLocationManagerDelegate, UNUserNotificationCenterDelegate, WKUIDelegate, WKNavigationDelegate, UIGestureRecognizerDelegate, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
        weak var web: WKWebView?
        private let location = CLLocationManager()
        private let motion = CMMotionManager()
        private var motionSamples: [(x: Double, y: Double, size: Double)] = []
        private var tick = 0
        private var activity: Activity<Trip>? = Activity<Trip>.activities.first
        private var key: String?
        private var journey: String?
        private var updated = Date.distantPast
        private var alerts = TripAlerts()
        private var boardingArrived = false
        private var boardedPlace = ""
        private var boardedDisplayPlace = ""
        private var boardedGuidance = ""
        private var boardedNotificationBody = ""
        private var skipAlightStart = false
        private var skipBoardStart = false
        private var boardingArrivalDelivered = false
        private var pendingArrival: DispatchWorkItem?
        private var lastContent: Trip.ContentState?
        private var islandRotation: Task<Void, Never>?
        private var islandPublishTask: Task<Void, Never>?
        private var islandPublishToken = UUID()
        private var pendingIslandContent: ActivityContent<Trip.ContentState>?
        private var islandResetting = false
        private var gpsTracking = false
        private var tripTracking = false
        private var locationRunning = false
        private var heartbeat: Timer?
        private var lastFix: Date?
        private var commuteSending = false
        private var rail = false

        private let nav: Nav

        init(_ nav: Nav) {
            self.nav = nav
            super.init()
            location.delegate = self
            speech.delegate = self
            UNUserNotificationCenter.current().delegate = self
            for name in [AVAudioSession.routeChangeNotification, UIApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(audioRouteChanged), name: name, object: nil)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(resumeTracking), name: UIApplication.didBecomeActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(deliverCommute), name: Notification.Name("LivBusCommute"), object: nil)
            location.desiredAccuracy = kCLLocationAccuracyHundredMeters
            location.distanceFilter = 50
            location.pausesLocationUpdatesAutomatically = false
            location.allowsBackgroundLocationUpdates = false
            location.showsBackgroundLocationIndicator = false
            // 실제 승차·하차 알림이 켜진 동안만 백그라운드 위치를 사용해요.
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard tripTracking, let fix = locations.last, fix.horizontalAccuracy >= 0 else { return }
            lastFix = fix.timestamp
            guard gpsTracking || UIApplication.shared.applicationState == .background else { return } // 정확도가 낮아도 버스·열차 정보는 새로 받아요.
            let here = fix.coordinate
            web?.evaluateJavaScript("window.__busTick && window.__busTick(\(here.latitude), \(here.longitude), \(fix.timestamp.timeIntervalSince1970 * 1000), \(fix.horizontalAccuracy))")
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
        @objc private func resumeTracking() {
            updateLocationTracking()
            if tripTracking { web?.evaluateJavaScript("window.__busHeartbeat && window.__busHeartbeat(true)") }
            deliverCommute()
            pushDiagnostics()
        }
        @objc private func deliverCommute() {
            guard !commuteSending, web?.url?.host == BusWeb.host, let target = UserDefaults.standard.string(forKey: "livbus.pendingCommute"),
                  ["home","work"].contains(target), let web else { return }
            commuteSending = true
            web.evaluateJavaScript("window.__livBusCommute ? window.__livBusCommute('\(target)') : false") { [weak self] result, _ in
                self?.commuteSending = false
                if result as? Bool == true && UserDefaults.standard.string(forKey: "livbus.pendingCommute") == target {
                    UserDefaults.standard.removeObject(forKey: "livbus.pendingCommute")
                }
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView.url?.host == BusWeb.host else { return }
            resumeTracking()
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }
        private func pushDiagnostics() {
            guard web?.url?.host == BusWeb.host else { return }
            let permission = location.authorizationStatus.rawValue
            let age = lastFix.map { max(0, Int(Date().timeIntervalSince($0))) } ?? -1
            let active = tripTracking, running = locationRunning
            let allowed = ActivityAuthorizationInfo().areActivitiesEnabled
            let island = activity != nil
            UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
                let notifications = settings.authorizationStatus.rawValue
                DispatchQueue.main.async {
                    self?.web?.evaluateJavaScript("window.__livBusDiagnostic && window.__livBusDiagnostic({permission:\(permission), age:\(age), tracking:\(active), running:\(running), islandAllowed:\(allowed), island:\(island), notifications:\(notifications)})")
                }
            }
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { updateLocationTracking() }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.host == BusWeb.host,
                  message.frameInfo.securityOrigin.protocol == "https", let data = message.body as? [String: Any] else { return }
            #if targetEnvironment(simulator)
            if let result = data["dailyCheck"] as? String, ProcessInfo.processInfo.environment["BUS_DEMO"] != nil {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("daily-check.txt")
                try? result.write(to: file, atomically: true, encoding: .utf8)
                return
            }
            #endif
            if let code = data["widgetFavoriteCopy"] as? String, code.hasPrefix("LB1."), code.count <= 150_000 {
                UIPasteboard.general.string = code
                web?.evaluateJavaScript("window.__livBusWidgetCopied && window.__livBusWidgetCopied()")
                return
            }
            if let mode = data["audioOutput"] as? String {
                alertAudioMode = mode == "always" ? "always" : "bluetooth"
                stopIfAudioDisallowed()
                pushRoute()
                return
            }
            if let enabled = data["sleepAlert"] as? Bool {
                sleepAlert = enabled
                if !enabled { cancelSleepAlert() }
                return
            }
            if data["audioRoute"] != nil { pushRoute(); return }
            if let action = data["islandAction"] as? String, action == "refresh" || action == "forceStop" {
                resetIsland(action)
                return
            }
            if let pick = data["voicePick"] as? String {
                voicePick = pick
                pushVoices()
                return
            }
            if data["voicePreview"] != nil { playAlert("천호역까지 한 개 역 남았습니다. 하차 준비를 하세요."); return }
            if data["alarmStart"] as? Bool == true || data["guidanceUpdate"] as? Bool == true {
                let boarding = data["boarding"] as? Bool == true
                let started = data["alarmStart"] as? Bool == true
                let skip = started && (boarding ? skipBoardStart : skipAlightStart)
                if started { skipAlightStart = false; skipBoardStart = false }
                let info = guidanceSpeech(data, includeStation: boarding)
                let targetName = data["targetName"] as? String ?? ""
                let speechName = data["speechName"] as? String ?? targetName
                var prefix = ""
                if started {
                    if boarding {
                        if !skip { prefix = "승차 알림을 시작합니다." }
                    } else {
                        let railTarget = data["rail"] as? Bool == true
                        let destination = speechName.isEmpty ? "" : speechName + (railTarget ? (speechName.hasSuffix("역") ? "까지 " : " 역까지 ") : (speechName.hasSuffix("정류장") ? "까지 " : " 정류장까지 "))
                        let boardingPrefix = skip && !boardingArrivalDelivered && !boardedPlace.isEmpty ? "\(boardedPlace)에 도착했습니다. " : ""
                        prefix = boardingPrefix + destination + "하차 알림을 시작합니다."
                    }
                }
                // 세 개보다 많이 남았으면 시작 안내 끝에 남은 시간과 개수를 덧붙여요.
                var remaining = ""
                if started, let left = data["startLeft"] as? Int, left > 3 {
                    rail = data["rail"] as? Bool == true
                    let eta = (data["startEta"] as? NSNumber)?.intValue
                    if boarding {
                        remaining = sentence(data["countName"] as? String ?? speechName, left: left, boarding: true,
                                             number: "", moving: false, etaSeconds: eta)
                    } else {
                        let minutes = eta.map { $0 > 0 ? "\(max(1, $0 / 60))분, " : "" } ?? ""
                        remaining = "\(minutes)\(countWord(left)) 개 전입니다."
                    }
                }
                let text = [prefix, info, remaining].filter { !$0.isEmpty }.joined(separator: " ")
                // 배너에는 음성 문장 대신 짧은 항목만 보여요.
                let place = data["startPlace"] as? String ?? targetName
                let summary = [guidanceNotification(data), data["startSummary"] as? String ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                if !text.isEmpty {
                    if data["sound"] as? Bool ?? true { playAlert(text) }
                    if !boarding {
                        if started {
                            let title = place.isEmpty ? "하차 알림 시작" : "\(place) 하차 알림 시작"
                            send(title, summary, id: "bus-alight-start")
                        } else {
                            send("\(place) 하차 안내", summary, id: "bus-alight-guidance")
                        }
                    } else if !remaining.isEmpty {
                        send("\(place) 승차 알림 시작", summary, id: "bus-board-start")
                    }
                }
                return
            }
            if data["arrived"] as? Bool == true {
                guard key != nil, alerts.shouldNotify(left: 0, steps: [], stale: false) else { return }
                let body = data["body"] as? String ?? ""
                if body.contains("승차 알림을 시작합니다.") { skipBoardStart = true }
                if data["sound"] as? Bool ?? true { playAlert(body) }
                send(data["notificationTitle"] as? String ?? data["title"] as? String ?? "정류장 도착",
                     data["notificationBody"] as? String ?? body, id: "bus-0")
                return
            }
            if let tab = data["nav"] as? String {
                nav.tab = tab
                nav.covered = data["covered"] as? Bool ?? false
                nav.canGoBack = data["back"] as? Bool ?? false
                nav.canReset = data["reset"] as? Bool ?? false
                return
            }
            if let kind = data["haptic"] as? String {
                if kind == "success" { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                return
            }
            if let enabled = data["motion"] as? Bool {
                setMotion(enabled)
                return
            }
            if data["diagnostics"] as? Bool == true { pushDiagnostics(); return }
            if let enabled = data["trackingActive"] as? Bool {
                tripTracking = enabled
                updateLocationTracking()
                return
            }
            if let enabled = data["gpsTracking"] as? Bool {
                gpsTracking = enabled
                updateLocationTracking()
                return
            }
            // 승차역에 도착한 뒤 길 안내가 하차 알림으로 넘어갔어요.
            if data["boarded"] as? Bool == true {
                guard boardingArrived else { return }
                cancelArrival()
                skipAlightStart = true
                // 다음 실제 하차 목표 및 문/빠른 하차 데이터가 들어왔을 때 한 번만 안내해요.
                return
            }
            if data["stop"] as? Bool == true { cancelSleepAlert(); tripTracking = false; gpsTracking = false; updateLocationTracking(); setMotion(false); skipAlightStart = false; skipBoardStart = false; cancelArrival(); endActivities(); key = nil; return }
            guard let id = data["key"] as? String, let number = data["number"] as? String,
                  let endpoints = data["endpoints"] as? String, let left = data["left"] as? Int,
                  let json = data["diagram"] as? String,
                  let diagram = try? JSONDecoder().decode(RouteDiagram.self, from: Data(json.utf8)) else { return }
            rail = data["rail"] as? Bool == true
            let incomingJourney = data["journey"] as? String
            if key != id {
                cancelSleepAlert()
                cancelArrival()
                departureAnnounced = false
                // 백그라운드에서는 실시간 현황을 새로 만들 수 없어서, 같은 노선이면 그대로 이어 써요.
                if key != nil, (incomingJourney != nil && incomingJourney == journey || (activity?.attributes.number == number && (activity?.attributes.rail == true) == rail)) {
                    islandRotation?.cancel()
                    islandRotation = nil
                    lastContent = nil
                } else {
                    endActivities()
                }
                key = id
                updated = .distantPast
                alerts = TripAlerts()
                askNotification { _ in }
            }
            journey = incomingJourney
            let target = data["target"] as? String ?? ""
            let boarding = data["boarding"] as? Bool == true
            let rawDoorSide = data["doorSide"] as? String
            let doorSide = rail && !boarding && (rawDoorSide == "왼쪽" || rawDoorSide == "오른쪽") ? rawDoorSide : nil
            let guidance = guidanceSpeech(data, includeStation: boarding)
            let steps = data["alertSteps"] as? [Int] ?? [1, 2, 3]
            let timestamp = data["checkedAt"] as? Double ?? 0
            let checkedAt = timestamp > 0 ? Date(timeIntervalSince1970: timestamp / 1000) : Date()
            let expires = checkedAt.addingTimeInterval(Trip.freshSeconds(rail))
            let stale = data["stale"] as? Bool == true || expires <= Date()
            let moving = data["moving"] as? Bool ?? false
            if sleepAlert && !boarding && !stale && left == 1 {
                scheduleSleepAlert(diagram.displayTarget ?? target, body: guidanceNotification(data), id: id)
            }
            else { cancelSleepAlert() }
            let notify = (!moving || left == 0) && alerts.shouldNotify(left: left, steps: steps, stale: stale)
            let departureNotice = left == 1 && (steps.contains(1) || (boarding && !guidance.isEmpty)) && moving && !departureAnnounced && !stale
            if departureNotice { departureAnnounced = true }
            // 길 안내는 도착 뒤에도 다음 단계가 이어져요.
            let continues = data["continues"] as? Bool == true
            let boardNext = boarding && continues
            if notify || departureNotice {
                let sound = data["sound"] as? Bool ?? true
                let route = rail ? number : "\(number)번"
                let vehicle = rail ? "열차" : "버스"
                var body = sentence(target, left: left, boarding: boarding, number: number, moving: moving,
                                    etaSeconds: (data["etaSeconds"] as? NSNumber)?.intValue)
                if (departureNotice || (boarding && left == 0)), !guidance.isEmpty { body += " " + guidance }
                if !boarding, left == 0, let arrival = data["arrivalBody"] as? String, !arrival.isEmpty {
                    body = arrival
                    if arrival.contains("승차 알림을 시작합니다.") { skipBoardStart = true }
                }
                if !boarding, departureNotice, let transfer = data["transferNotice"] as? String, !transfer.isEmpty {
                    body += " 이번 \(rail ? "역" : "정류장")에서 " + transfer
                }
                if boarding, left == 0 {
                    boardedPlace = arrivalPlace(target)
                    boardedDisplayPlace = diagram.displayTarget ?? target
                    boardingArrivalDelivered = false
                    boardedGuidance = guidance
                    boardedNotificationBody = (data["notificationBody"] as? String ?? "")
                        .replacingOccurrences(of: " · 승차알림 종료됨", with: "")
                        .replacingOccurrences(of: "승차알림 종료됨", with: "")
                }
                let notificationTitle = data["notificationTitle"] as? String
                let notificationBody = data["notificationBody"] as? String ?? body
                let announce: () -> Void = { [weak self] in
                    guard let self else { return }
                    if sound { self.playAlert(body) }
                    if left == 0 {
                        if boardNext { self.boardingArrivalDelivered = true }
                        self.send(notificationTitle ?? route, notificationBody, id: "bus-0")
                    } else if left == 1, moving {
                        self.send(notificationTitle ?? "\(route) 도착 안내", notificationBody, id: "bus-departure")
                    } else {
                        self.send(notificationTitle ?? ("\(route) " + (boarding ? "승차할 \(vehicle) 접근중" : "하차 준비") + " · \(left)개 전"),
                                  notificationBody, id: "bus-\(left)")
                    }
                }
                if left == 0, boardNext {
                    // 바로 하차 알림으로 넘어가면 「하차 알림 시작」 안내만 들려줘요.
                    boardingArrived = true
                    let work = DispatchWorkItem(block: announce)
                    pendingArrival = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
                } else {
                    announce()
                }
            }
            // 실시간 현황만 껐으면 알림과 위치 갱신은 그대로 둬요.
            let live = data["live"] as? Bool ?? true
            if !live, activity != nil { endActivities() }
            var next = Trip.ContentState(left: left, eta: data["eta"] as? String ?? "", status: data["status"] as? String ?? "",
                                         target: target, diagram: diagram, tick: tick, checkedAt: checkedAt, stale: stale)
            next.routeNumber = number
            next.routeEndpoints = endpoints
            next.routeRail = rail
            next.boarding = boarding
            next.etaEstimated = data["etaEstimated"] as? Bool ?? false
            next.etaSeconds = data["etaSeconds"] as? Int
            if let seconds = next.etaSeconds {
                next.etaSampleAt = Date().addingTimeInterval(Double(seconds))
            }
            next.doorSide = doorSide
            next.alternate = lastContent?.alternate ?? false
            next.compactPhase = lastContent?.compactPhase ?? 0
            next.rotation = lastContent?.rotation ?? 0
            next.slid = lastContent?.slid
            next.nameStep = lastContent?.nameStep
            if let transfer = data["transfer"] as? String, !transfer.isEmpty {
                next.transfer = transfer
                next.transferShort = data["transferShort"] as? Bool ?? false
                next.transferStops = data["transferStops"] as? [Int]
                next.transferLine = data["transferLine"] as? String
                next.transferColor = data["transferColor"] as? String
                next.transferAt = (data["transferAt"] as? [Double])?.map { Date(timeIntervalSince1970: $0 / 1000) }
            }
            if left == 0, !continues {
                islandRotation?.cancel()
                islandRotation = nil
                cancelIslandPublish()
                guard notify else { return }
                if let activity {
                    self.activity = nil
                    Task { await activity.end(.init(state: next, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(15))) }
                }
                return
            }
            // 화면을 다시 읽은 시각으로 마지막 위치 확인 시간을 연장하지 않습니다.
            let alightMarkerChanged = next.diagram.nodes.map(\.alightMarker) != (lastContent?.diagram.nodes.map(\.alightMarker) ?? [])
            guard live, !islandResetting, !alerts.arrived || continues, next != lastContent,
                  (gpsTracking && lastContent?.left != left) || lastContent?.stale != stale
                    || alightMarkerChanged || Date().timeIntervalSince(updated) >= 2 else { return }
            tick += 1
            var activityState = next
            activityState.tick = tick
            let content = ActivityContent(state: activityState, staleDate: stale ? Date() : expires)
            if let activity { publishIsland(content, to: activity) }
            else { activity = try? Activity.request(attributes: Trip(number: number, endpoints: endpoints, rail: rail), content: content, pushType: nil) }
            if activity != nil {
                lastContent = activityState
                startIslandRotation()
            }
            updated = Date()
        }

        // 아이폰의 위치 허용 창 다음에 웹 화면이 같은 것을 한 번 더 묻지 않게 해요(비공개 설정).
        @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
        func allowLocation(_ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo,
                           decision: @escaping (WKPermissionDecision) -> Void) {
            decision(origin.host == BusWeb.host && origin.protocol == "https" ? .grant : .prompt)
        }

        // 화면 왼쪽 끝에서 밀면 이전 화면으로 가요.
        @objc func swipeBack(_ swipe: UIScreenEdgePanGestureRecognizer) {
            if swipe.state == .ended, swipe.translation(in: swipe.view).x > 60 { nav.back() }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // 웹의 confirm/alert 창은 앱에서 그냥은 안 떠서, 아이폰 알림창으로 보여줘요.
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in completionHandler(false) })
            let ends = message.contains("종료") || message.contains("삭제")
            alert.addAction(UIAlertAction(title: ends ? "확인" : "설정하기", style: ends ? .destructive : .default) { _ in completionHandler(true) })
            if !present(alert, from: webView) { completionHandler(false) }
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in completionHandler() })
            if !present(alert, from: webView) { completionHandler() }
        }

        private func present(_ alert: UIAlertController, from webView: WKWebView) -> Bool {
            guard var top = webView.window?.rootViewController else { return false }
            while let next = top.presentedViewController { top = next }
            if top is UIAlertController { return false }
            top.present(alert, animated: true)
            return true
        }

        private func askNotification(_ done: @escaping (Bool) -> Void) {
            #if targetEnvironment(simulator)
            // 자동 화면 점검에서만 권한 창을 띄우지 않습니다. 알림 시점 검사는 CheckAlerts가 담당합니다.
            if ProcessInfo.processInfo.environment["BUS_DEMO"] != nil { done(false); return }
            #endif
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                DispatchQueue.main.async {
                    self.web?.evaluateJavaScript("window.__busNotify = \(granted)")
                    done(granted)
                }
            }
        }

        private func send(_ title: String, _ body: String, id: String) {
            askNotification { granted in
                guard granted else { return }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                // 시스템 알림은 무음/진동, 효과음과 TTS는 선택한 재생 조건에 따라 playAlert에서 내요.
                content.sound = UNNotificationSound(named: UNNotificationSoundName("silent.caf"))
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            }
        }

        // 앱을 보고 있을 때도 배너와 소리로 알려요.
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .list, .sound])
        }

        private var sleepAlert = false
        private var sleepAlertKey: String?
        private func cancelSleepAlert() {
            guard sleepAlertKey != nil else { return }
            sleepAlertKey = nil
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["bus-sleep-reminder"])
        }
        private func scheduleSleepAlert(_ target: String, body: String, id: String) {
            guard sleepAlertKey != id else { return }
            sleepAlertKey = id
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            askNotification { [weak self] granted in
                guard granted, let self, self.sleepAlertKey == id else { return }
                let content = UNMutableNotificationContent()
                content.title = target.isEmpty ? "하차 준비" : "\(target) 하차 준비"
                content.body = body
                // 기존 블루투스/음성 재생 정책은 변경하지 않습니다.
                content.sound = UNNotificationSound(named: UNNotificationSoundName("silent.caf"))
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false)
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "bus-sleep-reminder", content: content, trigger: trigger))
            }
        }

        private var player: AVAudioPlayer?
        private let speech = AVSpeechSynthesizer()
        private var pendingSpeech: String?
        private var speechQueue: [String] = []
        private var audioRelease: DispatchWorkItem?
        private var activeUtterance: AVSpeechUtterance?
        private var departureAnnounced = false
        private var voicePick = "yuna"
        private var alertAudioMode = "bluetooth"

        private var bluetooth: Bool {
            AVAudioSession.sharedInstance().currentRoute.outputs.contains {
                [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP].contains($0.portType)
            }
        }

        private var audioAllowed: Bool { alertAudioMode == "always" || bluetooth }

        private func stopIfAudioDisallowed() {
            if !audioAllowed, player != nil || speech.isSpeaking || pendingSpeech != nil || activeUtterance != nil || !speechQueue.isEmpty {
                stopSound()
            }
        }

        private func pushRoute() {
            web?.evaluateJavaScript("window.__busBluetooth = \(bluetooth); window.__busAudioAllowed = \(audioAllowed); window.__busAudioMode = '\(alertAudioMode)'; window.paintAlertSound && paintAlertSound(); window.renderAudioOutputButtons && renderAudioOutputButtons()")
        }

        @objc func audioRouteChanged() {
            DispatchQueue.main.async {
                // 블루투스 전용일 때만 연결이 끊기면 재생을 중단해요.
                self.stopIfAudioDisallowed()
                self.pushRoute()
                self.pushVoices()
            }
        }

        // 음성 안내 문장. 화면 알림은 브리지의 짧은 요약을 사용해요.
        private func place(_ name: String) -> String {
            if rail {
                if name.hasSuffix("역") { return name }
                return name.contains(", ") ? name + " 역" : name + "역"
            }
            return name
        }

        private func arrivalPlace(_ name: String) -> String {
            rail || name.hasSuffix("정류장") ? place(name) : name + " 정류장"
        }

        private func guidanceNotification(_ data: [String: Any]) -> String {
            guard data["rail"] as? Bool == true else { return "" }
            var parts: [String] = []
            if let transfer = data["fastTransfer"] as? String, !transfer.isEmpty {
                parts.append("빠른 환승 \(transfer)")
            } else if let exit = data["fastExit"] as? String, !exit.isEmpty {
                parts.append("빠른 하차 \(exit)")
            }
            if let side = data["doorSide"] as? String, side == "왼쪽" || side == "오른쪽" {
                parts.append("내리는 문 \(side)")
            }
            return parts.joined(separator: " · ")
        }

        // 빠른 환승을 우선하고, 승차 안내는 실제 하차할 역을 명시해요.
        private func guidanceSpeech(_ data: [String: Any], includeStation: Bool) -> String {
            guard data["rail"] as? Bool == true else { return "" }
            var parts: [String] = []
            if let side = data["doorSide"] as? String, side == "왼쪽" || side == "오른쪽" {
                parts.append("내리실 문은 \(side)입니다.")
            }
            if let transfer = data["fastTransfer"] as? String, !transfer.isEmpty {
                parts.append("빠른 환승은 \(transfer)입니다.")
            } else if let exit = data["fastExit"] as? String, !exit.isEmpty {
                parts.append("빠른 하차는 \(exit)입니다.")
            }
            if includeStation, !parts.isEmpty, let name = (data["guidanceSpeechTarget"] ?? data["guidanceTarget"]) as? String, !name.isEmpty {
                let base = name.hasSuffix("역") ? String(name.dropLast()).trimmingCharacters(in: .whitespaces) : name
                parts.insert("하차역은 \(base) 역입니다.", at: 0)
            }
            return parts.joined(separator: " ")
        }

        private func sentence(_ name: String, left: Int, boarding: Bool, number: String, moving: Bool, etaSeconds: Int?) -> String {
            if left == 0 {
                return "\(arrivalPlace(name))에 도착했습니다. \(boarding ? "승차" : "하차") 알림을 종료합니다."
            }
            let count = countWord(left)
            let minutes = etaSeconds.map { $0 > 0 ? "\(max(1, $0 / 60))분, " : "" } ?? ""
            if left == 1, moving {
                if rail {
                    if name.contains(", ") { return "이번 역은 \(place(name))입니다." }
                    let base = name.hasSuffix("역") ? String(name.dropLast()) : name
                    return "이번 역은 \(base), \(base) 역입니다."
                }
                return "\(arrivalPlace(name))에 곧 도착합니다."
            }
            if rail {
                return "\(place(name))까지 \(minutes)\(count) 개 전입니다."
            }
            let busPlace = name.hasSuffix("정류장") ? name : name + " 정류장"
            return "\(busPlace)까지 \(minutes)\(count) 개 전입니다."
        }

        private func voices(_ english: String, _ korean: String) -> [AVSpeechSynthesisVoice] {
            AVSpeechSynthesisVoice.speechVoices().filter {
                $0.language == "ko-KR" && ($0.name.contains(english) || $0.name.contains(korean) || $0.identifier.contains(english))
            }
        }

        // 시리 음성은 iOS 가 앱에 내주지 않을 수 있어요. 목록에 없으면 알려진 식별자도 찾아봐요.
        private func siriVoice() -> AVSpeechSynthesisVoice? {
            let listed = AVSpeechSynthesisVoice.speechVoices().filter {
                $0.language == "ko-KR" && $0.identifier.lowercased().contains("siri")
            }
            return listed.first { $0.name.contains("2") }
                ?? listed.first
                ?? ["com.apple.ttsbundle.siri_female_ko-KR_compact", "com.apple.ttsbundle.siri_male_ko-KR_compact"]
                    .compactMap { AVSpeechSynthesisVoice(identifier: $0) }.first
        }

        // 설정 탭에서 고른 목소리. 유나는 프리미엄, 소라는 고품질을 먼저 찾고 없으면 다음 품질로 넘어가요.
        private func koreanVoice() -> AVSpeechSynthesisVoice? {
            let yuna = voices("Yuna", "유나")
            let fallback = yuna.first { $0.quality == .premium }
                ?? yuna.first { $0.quality == .enhanced }
                ?? yuna.first
                ?? AVSpeechSynthesisVoice(language: "ko-KR")
            if voicePick == "siri" { return siriVoice() ?? fallback }
            guard voicePick == "sora" else { return fallback }
            let sora = voices("Sora", "소라")
            return sora.first { $0.quality == .enhanced }
                ?? sora.first { $0.quality == .premium }
                ?? sora.first
                ?? fallback
        }

        private func pushVoices() {
            let yuna = voices("Yuna", "유나").contains { $0.quality == .premium }
            let sora = voices("Sora", "소라").contains { $0.quality != .default }
            web?.evaluateJavaScript("window.__busVoices = {yuna: \(yuna), sora: \(sora), siri: \(siriVoice() != nil)}; window.renderSettings && renderSettings()")
        }

        // 설정에서 고른 재생 조건에 맞을 때 「솔!」 효과음 뒤에 안내를 읽어요.
        // 음성이 숫자를 바르게 읽게 개수는 「다섯」, 분은 「구분」처럼 한글로 바꿔요.
        private func countWord(_ n: Int) -> String {
            guard (1..<100).contains(n) else { return "\(n)" }
            if n == 20 { return "스무" }
            let tens = ["", "열", "스물", "서른", "마흔", "쉰", "예순", "일흔", "여든", "아흔"]
            let ones = ["", "한", "두", "세", "네", "다섯", "여섯", "일곱", "여덟", "아홉"]
            return tens[n / 10] + ones[n % 10]
        }

        private func playAlert(_ text: String) {
            guard audioAllowed else { return }
            if player != nil || pendingSpeech != nil || activeUtterance != nil {
                if speechQueue.last != text { speechQueue.append(text) }
                return
            }
            beginAlert(text)
        }

        private func beginAlert(_ text: String) {
            audioRelease?.cancel()
            audioRelease = nil
            guard audioAllowed else { stopSound(); return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, options: [.duckOthers])
                try session.setActive(true)
            } catch { speechQueue.removeAll(); releaseAudio(); return }
            guard audioAllowed else { stopSound(); return }
            pendingSpeech = text
            if let url = Bundle.main.url(forResource: "ding", withExtension: "m4a"),
               let ding = try? AVAudioPlayer(contentsOf: url) {
                ding.delegate = self
                player = ding
                if ding.play() { return }
                player = nil
            }
            speak()
        }

        // 버스 노선 번호는 숫자를 한 자리씩 읽고 0은 공으로 발음해요.
        private func pronounceBusNumbers(_ text: String) -> String {
            let digits = ["공", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구"]
            guard let regex = try? NSRegularExpression(pattern: #"\d{2,4}(?=번)"#) else { return text }
            let source = text as NSString
            var result = text
            for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
                let number = source.substring(with: match.range)
                let spoken = number.compactMap { $0.wholeNumberValue }.map { digits[$0] }.joined(separator: ", ")
                if let range = Range(match.range, in: result) {
                    result.replaceSubrange(range, with: spoken)
                }
            }
            return result
        }

        private func pronounceMinutes(_ text: String) -> String {
            let digits = ["", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구"]
            var result = text
            while let range = result.range(of: "(?<![0-9])[0-9]{1,2}분", options: .regularExpression),
                  let n = Int(result[range].dropLast()) {
                let tens = n < 10 ? "" : (n < 20 ? "십" : digits[n / 10] + "십")
                result.replaceSubrange(range, with: (n == 0 ? "영" : tens + digits[n % 10]) + "분")
            }
            return result
        }

        private func speak() {
            guard let text = pendingSpeech, audioAllowed else { stopSound(); return }
            pendingSpeech = nil
            // 음성에서만 짧은 한자어 번호와 자연스러운 쉼을 사용합니다.
            let digits = ["영", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구"]
            func numberWord(_ number: Int) -> String {
                if number < 10 { return digits[number] }
                if number < 100 { return (number < 20 ? "십" : digits[number / 10] + "십") + (number % 10 == 0 ? "" : digits[number % 10]) }
                return String(number)
            }
            let speechText = text.components(separatedBy: ".").map { part -> String in
                guard part.contains("빠른 하차") || part.contains("빠른 환승"),
                      let regex = try? NSRegularExpression(pattern: #"([0-9]+)\s*-\s*([0-9]+)"#) else { return part }
                let source = part as NSString
                var result = part
                for match in regex.matches(in: part, range: NSRange(location: 0, length: source.length)).reversed() {
                    guard let car = Int(source.substring(with: match.range(at: 1))),
                          let door = Int(source.substring(with: match.range(at: 2))),
                          let range = Range(match.range, in: result) else { continue }
                    result.replaceSubrange(range, with: "\(numberWord(car)), 다시 \(numberWord(door))")
                }
                return result
            }.joined(separator: ".").replacingOccurrences(of: #"(?i)\bDDP\b"#, with: "디디피", options: .regularExpression)
            let numbered = pronounceMinutes(pronounceBusNumbers(speechText))
            // 「여섯개 전」처럼 붙여 읽어야 자연스러워요. 화면·알림 글자는 그대로 둬요.
            let spoken = numbered.replacingOccurrences(of: "(?<=[가-힣])\\.(?=[가-힣])", with: ", ", options: .regularExpression)
                .replacingOccurrences(of: " 개 전", with: "개 전")
            let utterance = AVSpeechUtterance(string: spoken)
            utterance.voice = koreanVoice()
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
            utterance.pitchMultiplier = 1.0
            utterance.volume = 1.0
            activeUtterance = utterance
            speech.speak(utterance)
        }

        private func stopSound() {
            speechQueue.removeAll()
            player?.stop()
            player = nil
            pendingSpeech = nil
            activeUtterance = nil
            if speech.isSpeaking { speech.stopSpeaking(at: .immediate) }
            releaseAudio()
        }

        // 줄였던 음악 소리를 다시 키워요.
        private func releaseAudio(_ attempt: Int = 0) {
            audioRelease?.cancel()
            audioRelease = nil
            guard player == nil, pendingSpeech == nil, activeUtterance == nil else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                guard attempt < 3 else { return }
                let work = DispatchWorkItem { [weak self] in self?.releaseAudio(attempt + 1) }
                audioRelease = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * Double(attempt + 1), execute: work)
            }
        }

        func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
            guard finished === player else { return }
            player = nil
            speak()
        }

        func audioPlayerDecodeErrorDidOccur(_ failed: AVAudioPlayer, error: Error?) {
            guard failed === player else { return }
            player = nil
            speak()
        }

        private func finishSpeech(_ utterance: AVSpeechUtterance) {
            // 이전 안내의 종료 콜백이 새 안내의 세션을 해제하지 않게 해요.
            guard activeUtterance === utterance else { return }
            activeUtterance = nil
            if player == nil, pendingSpeech == nil {
                if !speechQueue.isEmpty { beginAlert(speechQueue.removeFirst()) }
                else { releaseAudio() }
            }
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            finishSpeech(utterance)
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            finishSpeech(utterance)
        }

        private func cancelArrival() {
            boardingArrived = false
            pendingArrival?.cancel()
            pendingArrival = nil
        }

        // 지하철 하차 알림 중에만 가속도를 읽어, 1초 평균을 웹(motion.js)에 보내요.
        private func setMotion(_ enabled: Bool) {
            guard enabled, motion.isDeviceMotionAvailable else {
                motion.stopDeviceMotionUpdates()
                motionSamples = []
                return
            }
            guard !motion.isDeviceMotionActive else { return }
            motion.deviceMotionUpdateInterval = 0.1
            motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                let a = data.userAcceleration, r = data.attitude.rotationMatrix
                // 휴대폰 기준 가속도를 바닥 기준으로 돌려 수평 성분만 남겨요.
                self.motionSamples.append((r.m11 * a.x + r.m21 * a.y + r.m31 * a.z,
                                           r.m12 * a.x + r.m22 * a.y + r.m32 * a.z,
                                           (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()))
                guard self.motionSamples.count >= 10 else { return }
                let count = Double(self.motionSamples.count)
                let x = self.motionSamples.reduce(0.0) { $0 + $1.x } / count
                let y = self.motionSamples.reduce(0.0) { $0 + $1.y } / count
                let mean = self.motionSamples.reduce(0.0) { $0 + $1.size } / count
                let shake = (self.motionSamples.reduce(0.0) { $0 + ($1.size - mean) * ($1.size - mean) } / count).squareRoot()
                self.motionSamples = []
                self.web?.evaluateJavaScript("window.__busMotion && window.__busMotion(\(x), \(y), \(shake), \(Date().timeIntervalSince1970 * 1000))")
            }
        }

        private func updateLocationTracking() {
            if !tripTracking {
                heartbeat?.invalidate(); heartbeat = nil
                if locationRunning { location.stopUpdatingLocation(); locationRunning = false }
                location.allowsBackgroundLocationUpdates = false
                location.showsBackgroundLocationIndicator = false
                return
            }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["BUS_DEMO"] != nil { return }
            #endif
            if heartbeat == nil {
                heartbeat = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                    self?.web?.evaluateJavaScript("window.__busHeartbeat && window.__busHeartbeat(false)")
                }
            }
            location.desiredAccuracy = gpsTracking ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
            location.distanceFilter = kCLDistanceFilterNone
            if location.authorizationStatus == .notDetermined {
                location.requestWhenInUseAuthorization()
                return
            }
            guard location.authorizationStatus == .authorizedWhenInUse || location.authorizationStatus == .authorizedAlways else {
                if locationRunning { location.stopUpdatingLocation(); locationRunning = false }
                location.allowsBackgroundLocationUpdates = false
                location.showsBackgroundLocationIndicator = false
                return
            }
            if !locationRunning {
                location.allowsBackgroundLocationUpdates = true
                location.showsBackgroundLocationIndicator = true
                location.startUpdatingLocation()
                locationRunning = true
            }
        }

        // ActivityKit 갱신은 한 번에 하나만 보내고, 대기 중인 상태는 최신 것으로 교체합니다.
        // API 조회와 글씨 교대가 겹쳐도 오래된 phase가 뒤늦게 덮어쓰지 않게 합니다.
        @MainActor private func publishIsland(_ content: ActivityContent<Trip.ContentState>, to activity: Activity<Trip>) {
            pendingIslandContent = content
            guard islandPublishTask == nil else { return }
            let token = islandPublishToken
            islandPublishTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, self.islandPublishToken == token, self.activity?.id == activity.id,
                          let content = self.pendingIslandContent else { break }
                    self.pendingIslandContent = nil
                    await activity.update(content)
                }
                if let self, self.islandPublishToken == token { self.islandPublishTask = nil }
            }
        }

        private func cancelIslandPublish() {
            islandPublishToken = UUID()
            islandPublishTask?.cancel()
            islandPublishTask = nil
            pendingIslandContent = nil
        }

        // 실행 시간이 허용되는 동안 단조 시계의 절대 3초 경계를 기준으로 교대합니다.
        // update() 완료 시간은 다음 전환 시각에 더하지 않으며, 밀린 갱신은 한꺼번에 재생하지 않아요.
        @MainActor private func startIslandRotation() {
            guard islandRotation == nil else { return }
            islandRotation = Task { @MainActor [weak self] in
                let interval: UInt64 = 3_000_000_000
                let epoch = DispatchTime.now().uptimeNanoseconds
                var lastSlot: UInt64 = 0
                while !Task.isCancelled {
                    let deadline = epoch + (lastSlot + 1) * interval
                    let now = DispatchTime.now().uptimeNanoseconds
                    if deadline > now {
                        do { try await Task.sleep(nanoseconds: deadline - now) }
                        catch { return }
                    }
                    guard !Task.isCancelled, let self, let activity = self.activity, var state = self.lastContent else { return }
                    let slot = (DispatchTime.now().uptimeNanoseconds - epoch) / interval
                    guard slot > lastSlot else { continue }
                    lastSlot = slot
                    state.alternate = slot % 2 == 1
                    state.compactPhase = Int(slot % 12)
                    state.rotation = Int(slot)
                    state.slid = false
                    state.nameStep = Int(slot) * 2
                    // 긴 환승 안내나 역 이름이 있을 때만 중간에 더 갱신해요.
                    // 그때는 흐르는 빛도 함께 시작해, 도중의 갱신에 끊기지 않게 해요.
                    let nameRoll = state.diagram.nodes.contains { $0.name.count >= 8 || ($0.subName.map { $0.count >= 5 } ?? false) || ($0.subName?.isEmpty == false && $0.name.count >= 5) }
                    let long = state.transfer?.isEmpty == false || nameRoll
                    let expires = (state.checkedAt ?? Date()).addingTimeInterval(Trip.freshSeconds(self.rail))
                    if !long, state.stale != true, expires > Date(), state.diagram.waveEnabled == true {
                        self.tick += 1
                        state.tick = self.tick
                    }
                    self.lastContent = state
                    self.publishIsland(.init(state: state, staleDate: state.stale == true ? Date() : expires), to: activity)
                    guard long else { continue }
                    // 1초에는 긴 환승 안내를 흘리고, 1.5초에는 두 줄에 안 들어가는 이름을 한 줄 넘겨요.
                    var steps: [(after: UInt64, slide: Bool)] = []
                    if state.transfer?.isEmpty == false { steps.append((1_000_000_000, true)) }
                    if nameRoll { steps.append((1_500_000_000, false)) }
                    for (order, step) in steps.enumerated() {
                        let stepAt = epoch + slot * interval + step.after
                        let current = DispatchTime.now().uptimeNanoseconds
                        if stepAt > current {
                            do { try await Task.sleep(nanoseconds: stepAt - current) }
                            catch { return }
                        }
                        guard !Task.isCancelled, self.activity?.id == activity.id,
                              var moved = self.lastContent, moved.rotation == Int(slot) else { break }
                        if step.slide { moved.slid = true }
                        else { moved.nameStep = Int(slot) * 2 + 1 }
                        let until = (moved.checkedAt ?? Date()).addingTimeInterval(Trip.freshSeconds(self.rail))
                        if order == 0, moved.stale != true, until > Date(), moved.diagram.waveEnabled == true {
                            self.tick += 1
                            moved.tick = self.tick
                        }
                        self.lastContent = moved
                        self.publishIsland(.init(state: moved, staleDate: moved.stale == true ? Date() : until), to: activity)
                    }
                }
            }
        }

        private func resetIsland(_ action: String) {
            guard !islandResetting else { return }
            islandResetting = true
            cancelIslandPublish()
            islandRotation?.cancel()
            islandRotation = nil
            activity = nil
            lastContent = nil
            updated = .distantPast
            // 이 작업은 화면의 ActivityKit만 종료해요. 알림·GPS·센서 상태는 그대로 유지합니다.
            let oldActivities = Activity<Trip>.activities
            Task { @MainActor [weak self] in
                for old in oldActivities {
                    await old.end(nil, dismissalPolicy: .immediate)
                }
                guard let self else { return }
                self.islandResetting = false
                self.web?.evaluateJavaScript("window.__livBusIslandActionDone && window.__livBusIslandActionDone('\(action)')", completionHandler: nil)
            }
        }

        private func endActivities() {
            journey = nil
            cancelIslandPublish()
            islandRotation?.cancel()
            islandRotation = nil
            activity = nil
            lastContent = nil
            updated = .distantPast
            for old in Activity<Trip>.activities where old.activityState == .active || old.activityState == .stale {
                Task { await old.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }
}
