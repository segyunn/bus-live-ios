import SwiftUI
import KakaoMapsSDK

struct NativeKakao: UIViewRepresentable {
    let stops:[Stop]
    let selected:Int?
    let failed:()->Void
    static let ready:Bool = {
        guard let key = Bundle.main.object(forInfoDictionaryKey:"KakaoNativeAppKey") as? String,
              !key.isEmpty,!key.contains("$") else { return false }
        SDKInitializer.InitSDK(appKey:key)
        return true
    }()
    final class Coordinator:NSObject,MapControllerDelegate {
        let owner:NativeKakao
        var controller:KMController?
        weak var box:KMViewContainer?
        init(_ owner:NativeKakao) { self.owner = owner }
        func addViews() {
            guard let stop = owner.stops.first(where:{$0.id == owner.selected}) ?? owner.stops.first else { return }
            let point = MapPoint(longitude:stop.lon,latitude:stop.lat)
            controller?.addView(MapviewInfo(viewName:"mapview",defaultPosition:point,defaultLevel:14))
        }
        func addViewSucceeded(_ viewName:String,viewInfoName:String) {
            guard let map = controller?.getView(viewName) as? KakaoMap else { return }
            map.viewRect = box?.bounds ?? .zero
            let manager = map.getShapeManager()
            let style = PerLevelPolylineStyle(bodyColor:.systemTeal,bodyWidth:5,level:0)
            manager.addPolylineStyleSet(PolylineStyleSet(styleSetID:"route",styles:[PolylineStyle(styles:[style])]))
            let layer = manager.addShapeLayer(layerID:"rides",zOrder:2000)
            let options = MapPolylineShapeOptions(styleID:"route",zOrder:1)
            let points = owner.stops.map { MapPoint(longitude:$0.lon,latitude:$0.lat) }
            if points.count>1 {
                options.polylines = [KakaoMapsSDK.MapPolyline(line:points,styleIndex:0)]
                layer?.addMapPolylineShape(options)?.show()
            }
        }
        func containerDidResized(_ size:CGSize) {
            (controller?.getView("mapview") as? KakaoMap)?.viewRect = CGRect(origin:.zero,size:size)
        }
        func authenticationFailed(_ errorCode:Int,desc:String) { DispatchQueue.main.async { self.owner.failed() } }
        func addViewFailed(_ viewName:String,viewInfoName:String) { DispatchQueue.main.async { self.owner.failed() } }
    }
    func makeCoordinator()->Coordinator { Coordinator(self) }
    func makeUIView(context:Context)->KMViewContainer {
        let view = KMViewContainer(frame:.zero)
        let c = context.coordinator
        c.box = view; c.controller = KMController(viewContainer:view)
        c.controller?.delegate = c
        _ = c.controller?.prepareEngine()
        c.controller?.activateEngine()
        return view
    }
    func updateUIView(_ view:KMViewContainer,context:Context) {}
    static func dismantleUIView(_ uiView:KMViewContainer,coordinator:Coordinator) {
        coordinator.controller?.pauseEngine()
        coordinator.controller?.resetEngine()
        coordinator.controller?.delegate = nil
    }
}
