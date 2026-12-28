import SwiftUI

struct Sample: Decodable {
    var file, number, endpoints, summary, status, target: String
    var diagram: RouteDiagram
    var unit: String? = nil
}

@main struct Snapshot {
    @MainActor static func main() throws {
        let folder = CommandLine.arguments[1], output = CommandLine.arguments[2]
        setvbuf(stdout, nil, _IONBF, 0) // 검사에 걸려 멈춰도 높이가 기록에 남게 해요.
        for font in ["Regular", "Medium", "SemiBold", "Bold", "ExtraBold", "Black"] {
            guard CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "Pretendard-\(font).otf") as CFURL, .process, nil) else { fatalError("font " + font) }
        }
        var samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: URL(fileURLWithPath: folder + "/samples.json")))
        if var edge = samples.first(where: { $0.file == "gap" }) {
            edge.file = "reported"
            edge.number = "85"
            edge.endpoints = "금강호휴게소 - 비응항"
            edge.summary = "3개 전 · 시간 정보 없음"
            edge.status = "연안사거리에 정차 중"
            edge.target = "조촌농협"
            let names = ["이마트.철길마을", "연안사거리", "동군산병원", "조촌동사거리", "조촌농협", "금강호휴게소"]
            for (index, name) in names.enumerated() { edge.diagram.nodes[index].name = name }
            edge.diagram.nodes[3].gap = false
            edge.diagram.nodes[4].gap = true
            edge.diagram.nodes[4].style = "alert"
            edge.diagram.nodes[4].dot = "alert"
            edge.diagram.nodes[4].mark = "🚨"
            edge.diagram.nodes[5].style = ""
            edge.diagram.nodes[5].dot = "end"
            edge.diagram.nodes[5].right = false
            edge.diagram.bubble = "1057"
            edge.diagram.main = "#E86B32"
            edge.diagram.line = "#F6966D"
            samples.append(edge)
            edge.file = "wide_number"
            edge.number = "3324(평일)"
            edge.endpoints = "강동공영차고지종점.환승센터 - 국민대학교정문.북악관앞"
            edge.summary = "100개 전 · 18분 26초 후 도착"
            edge.status = "잠실파크리오아파트상가.올림픽회관으로 이동 중"
            edge.target = "도곡1차아이파크.역삼청소년센터"
            samples.append(edge)
            edge.file = "gps_reported"
            edge.number = "12"
            edge.endpoints = "금강호휴게소 - 염전앞삼거리"
            edge.summary = "7개 전 · 경로 거리 약 1.3km"
            edge.status = "미장로사거리로 이동 중"
            edge.target = "LG서비스센터"
            samples.append(edge)

            edge.file = "route_7"
            edge.number = "7"
            edge.endpoints = "금강호휴게소 - 비응항"
            edge.summary = "3개 전 · 9분 53초 후 도착"
            edge.status = "서흥중학교에 정차 중"
            edge.target = "오투그란데"
            edge.diagram.bubble = "1040"
            let route7Stops = ["군산영생교회", "서흥중학교", "주공4차", "수송코아루", "오투그란데", "금강호휴게소"]
            for (index, name) in route7Stops.enumerated() { edge.diagram.nodes[index].name = name }
            samples.append(edge)

            // 지하철: 번호 뒤에 「번」이 없고, 긴 노선 이름도 잘리지 않아야 해요.
            edge.file = "metro_2"
            edge.unit = ""
            edge.number = "2호선"
            edge.endpoints = "성수 - 성수"
            edge.summary = "3개 전 · 성수행"
            edge.status = "역삼으로 이동 중"
            edge.target = "홍대입구"
            edge.diagram.bubble = "성수행"
            edge.diagram.main = "#00A84D"
            edge.diagram.line = "#4DC282"
            for (index, name) in ["선릉", "역삼", "강남", "교대", "홍대입구", "신촌"].enumerated() { edge.diagram.nodes[index].name = name }
            samples.append(edge)
            edge.file = "metro_long"
            edge.number = "수인분당선"
            edge.endpoints = "청량리 - 인천"
            edge.summary = "100개 전 · 행선지 미확인"
            edge.diagram.main = "#E0A800"
            edge.diagram.line = "#E9C24D"
            samples.append(edge)
        }
        for sample in samples {
            let parts = sample.summary.components(separatedBy: "개 전 · ")
            let header = RouteHeader(number: sample.number, endpoints: sample.endpoints, highlight: parts.count > 1 ? parts[0] + "개" : sample.summary,
                                     rest: parts.count > 1 ? " 전" : "", detail: parts.count > 1 ? parts[1] : "", numberColor: Color(hex: sample.diagram.line), unit: sample.unit ?? "번")
            // 유리 효과는 여기서 그릴 수 없어 어두운 반투명으로 대신해요.
            let lockContent = LockActivityCard(header: header, diagram: sample.diagram,
                                               status: sample.status, target: sample.target).frame(width: 370)
            let lockHeight = ImageRenderer(content: lockContent).nsImage?.size.height ?? 999
            print(sample.file, "lock screen height", lockHeight)
            if lockHeight > 160 { fatalError("lock screen too tall") }
            let lock = lockContent.background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 24))
            let number = RouteNumber(number: header.number, color: header.numberColor, size: IslandLayout.numberSize, unit: header.unit)
            let count = StopCount(highlight: header.highlight, rest: header.rest, size: IslandLayout.countSize)
            let details = ExpandedIslandDetails(endpoints: header.endpoints, detail: header.detail,
                                                status: sample.status, target: sample.target,
                                                diagram: sample.diagram)
            let islandWidth: CGFloat = sample.file == "wide_number" || sample.file == "metro_long" ? 345 : 374
            let cameraWidth: CGFloat = 126, outerInset: CGFloat = 13, cameraGap: CGFloat = 4
            let sideWidth = (islandWidth - cameraWidth) / 2 - outerInset - cameraGap
            let leading = IslandLayout.headline(number, edge: .leading).frame(width: sideWidth, alignment: .leading)
            let trailing = IslandLayout.headline(count, edge: .trailing).frame(width: sideWidth, alignment: .trailing)
            let bottom = details.frame(width: islandWidth - 2 * outerInset)
            let topHeight = max(ImageRenderer(content: leading).nsImage?.size.height ?? 999,
                                ImageRenderer(content: trailing).nsImage?.size.height ?? 999)
            // 제보 사진(3배율)에서 콘텐츠는 아래 13pt 전에 잘렸어요. 시스템이 제목과 아래 영역 사이에 둔 간격도 반영해요.
            let headlineBottom = IslandLayout.topMargin + topHeight
            let detailsTop = max(56, headlineBottom + 22) + IslandLayout.detailsTopInset
            let islandHeight: CGFloat = 160
            let contentBottom = islandHeight - 13
            let height = ImageRenderer(content: bottom).nsImage?.size.height ?? 999
            let clearance = contentBottom - detailsTop - height
            let gap = detailsTop - headlineBottom
            print(sample.file, "island heading gap", gap, "details height", height, "clearance before mask", clearance)
            if clearance < 4 || !(8...16).contains(gap) { fatalError("island content outside safe bounds") }
            let outline = RoundedRectangle(cornerRadius: 44, style: .continuous)
            let island = ZStack(alignment: .top) {
                Capsule().fill(Color.white.opacity(0.06)).frame(width: cameraWidth, height: 37).padding(.top, 7)
                HStack { leading; Spacer(minLength: 0); trailing }
                    .padding(.horizontal, outerInset).padding(.top, IslandLayout.topMargin)
                bottom.padding(.top, detailsTop)
            }.frame(width: islandWidth, height: islandHeight, alignment: .top)
                .mask(alignment: .top) { Rectangle().frame(height: contentBottom) }
                .clipShape(outline)
                .background(.black, in: outline)
            let compact = HStack(spacing: 0) {
                CompactIslandLabel(text: sample.file == "reported" ? "53" : header.number, color: header.numberColor)
                    .frame(width: 42, alignment: .leading)
                Color.clear.frame(width: 91)
                CompactIslandLabel(text: sample.file == "reported" ? "18개" : header.highlight, color: .white)
                    .frame(width: 42, alignment: .trailing)
            }.padding(.horizontal, 8).frame(height: 37).background(.black, in: Capsule())
            let compactWithClock = HStack(spacing: 20) {
                Text("16:42").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                compact
                Image(systemName: "cellularbars").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            }
            let renderer = ImageRenderer(content: VStack(spacing: 12) { compactWithClock; island; lock }
                .padding(12).background(Color(hex: "#505864")))
            renderer.scale = 3
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { fatalError("render failed") }
            try png.write(to: URL(fileURLWithPath: output + "/" + sample.file + ".png"))
        }
    }
}
