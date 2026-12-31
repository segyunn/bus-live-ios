import SwiftUI

struct BusPlace:Identifiable,Hashable {
    let id,name:String
    let lat,lon:Double
    let code:String
}
struct BoardSearch:View {
    let city:String
    @State var query = ""
    @State var places:[BusPlace] = []
    @State var message = "정류장 목록 받는 중"
    var body:some View {
        List {
            if !message.isEmpty { Text(message) }
            ForEach(places.lazy.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.code.contains(query) }.prefix(100).map{$0}) { stop in
                NavigationLink {
                    Arrivals(city:city,stop:stop)
                } label: {
                    VStack(alignment:.leading) { Text(stop.name); Text(stop.code).font(.caption) }
                }
            }
        }.searchable(text:$query,prompt:"정류장 이름 또는 번호")
        .navigationTitle("정류장 선택")
        .task {
            do {
                if city == "SEOUL" {
                    let raw = try await request("seoul-routes.json")
                    var stops = raw["stops"] as? Record ?? [:]
                    let changes = try? await request("seoul-master-overlay.json")
                    stops.merge(changes?["stops"] as? Record ?? [:]) { _,new in new }
                    places = stops.compactMap { id,value in
                        guard let row = value as? [Any],row.count>=4 else { return nil }
                        let ars = str(row[3])
                        guard !ars.isEmpty,ars.allSatisfy(\.isNumber) else { return nil }
                        return BusPlace(id:id,name:str(row[0]),lat:Double(str(row[1])) ?? 0,lon:Double(str(row[2])) ?? 0,code:String(("00000"+ars).suffix(5)))
                    }
                } else {
                    let raw = try await request("api/bus",["action":"cityStops","cityCode":city])
                    places = (raw["items"] as? [[Any]] ?? []).compactMap { r in
                        guard r.count>=4 else { return nil }
                        return BusPlace(id:str(r[0]),name:str(r[1]),lat:Double(str(r[2])) ?? 0,lon:Double(str(r[3])) ?? 0,code:str(r[0]))
                    }
                }
                places.sort { $0.name < $1.name }
                message = places.isEmpty ? "정류장 자료 없음":""
            } catch { message = "정류장 조회 실패" }
        }
    }
}
struct Arrivals:View {
    let city:String
    let stop:BusPlace
    @EnvironmentObject var model:Travel
    @State var rows:[Record] = []
    @State var busy = false
    @State var issue = ""
    func refresh() async {
        do {
            let result = try await request("api/bus",["action":"stopArrivals","cityCode":city,"stopId":stop.code])
            rows = (result["items"] as? [Record] ?? []).sorted { num($0["rem"]) < num($1["rem"]) }
            issue = rows.isEmpty ? "도착 정보 없음":""
        } catch { issue = "도착 정보 갱신 지연" }
    }
    func pick(_ row:Record) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let id = str(row["routeId"])
        do {
            let json = try await request("api/bus",["action":"stations","cityCode":city,"routeId":id])
            let stops = (json["items"] as? [Record] ?? []).sorted { num($0["ord"]) < num($1["ord"]) }
            let indexes = stops.indices.filter { str(stops[$0][city == "SEOUL" ? "st_id":"node_id"]) == stop.id }
            guard indexes.count == 1,let i = indexes.first else { issue = "방향 확인이 필요해요. 노선 검색에서 승차 지점을 선택해 주세요."; return }
            let path = stops.map { Stop(id:num($0["ord"]),name:str($0["name"]),lat:Double(str($0["lat"])) ?? 0,lon:Double(str($0["lon"])) ?? 0) }
            model.start(Ride(label:str(row["routeNo"]),color:"#386CDD",stops:path,city:city,route:id,board:i))
        } catch { issue = "노선 조회 실패" }
    }
    var body:some View {
        List {
            if !issue.isEmpty { Text(issue) }
            ForEach(rows.indices,id:\.self) { i in
                let row = rows[i]
                Button { Task { await pick(row) } } label: {
                    HStack {
                        Text(str(row["routeNo"])+"번").bold()
                        Text(str(row["nextStop"])).font(.caption)
                        Spacer()
                        Text("\(num(row["rem"]))전")
                        if num(row["sec"])>0 { Text("\((num(row["sec"])+59)/60)분") }
                        Image(systemName:"bell")
                    }
                }.disabled(busy).glassButtons()
            }
        }.navigationTitle(stop.name).refreshable { await refresh() }
        .task(id:model.trip?.id) {
            while model.trip == nil && !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for:.seconds(15))
            }
        }
    }
}

struct WalkSummary:View {
    let rides:[Ride]
    let from,to:Stop
    @State var text = ""
    var body:some View {
        Text(text).font(.caption).task {
            var pairs:[[[Double]]] = [],last = from
            for r in rides {
                let stop = r.stops[r.board]
                pairs.append([[last.lat,last.lon],[stop.lat,stop.lon]])
                last = r.stops[r.end!]
            }
            pairs.append([[last.lat,last.lon],[to.lat,to.lon]])
            do {
                var req = URLRequest(url:URL(string:"https://chltmddbsbus.vercel.app/api/bus?action=walk")!)
                req.httpMethod = "POST"
                req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject:["pairs":pairs])
                let (data,_) = try await URLSession.shared.data(for:req)
                guard let result = try JSONSerialization.jsonObject(with:data) as? Record,
                      let values = result["meters"] as? [Double],values.count == pairs.count else { return }
                text = values.enumerated().map { i,value in
                    let label = i == 0 ? "승차까지":i == rides.count ? "하차 후":"환승"
                    return label+" \(Int(value.rounded()))m"
                }.joined(separator:" · ")
            } catch { text = "" }
        }
    }
}
