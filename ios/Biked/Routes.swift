import MapKit
import SwiftUI

func coordinates(_ value: Value?) -> [CLLocationCoordinate2D] {
    value?.array.compactMap { p in
        guard let lat=p["lat"]?.number, let lon=p["lon"]?.number else{return nil}
        return .init(latitude:lat,longitude:lon)
    } ?? []
}
struct RoutesScreen: View {
    @EnvironmentObject var api:API
    let train:(Entry)->Void
    @State private var section=0
    @State private var q=""
    @State private var difficulty=""
    @State private var editing=false
    @State private var rev=0
    @State private var camera:MapCameraPosition = .userLocation(fallback:.automatic)
    @State private var bounds = ""
    @State private var limitKM = ""
    @State private var limitMinutes = ""
    @State private var bikeType = ""
    @State private var showFilters = false
    @State private var nearby:[Entry]=[]
    @State private var selected:Entry?
    var body:some View{VStack(spacing:8){
        HStack {
            Image(systemName: "magnifyingglass")
            TextField("Поиск маршрутов", text: $q)
            Button { showFilters = true } label: { Image(systemName: "slider.horizontal.3") }
                .accessibilityLabel("Фильтр маршрутов")
        }.padding(10).background(.thinMaterial, in: Capsule()).padding(.horizontal)
        SectionMenu(labels:["Карта","Сообщества","Мои"],selected:$section)
        if section==0 {Map(position:$camera){UserAnnotation();ForEach(nearby){route in
            let line=coordinates(route.fields["plan"]?["line"]);MapPolyline(coordinates:line).stroke(BikedColor.primary,lineWidth:3)
            if let p=line.first {Annotation(route.text("title") ?? "",coordinate:p){Button{selected=route}label:{Image(systemName:"bicycle.circle.fill").font(.title2)}}}
        }}
        .onMapCameraChange(frequency: .onEnd) { context in
            let region = context.region
            let halfLon = region.span.longitudeDelta / 2
            let halfLat = region.span.latitudeDelta / 2
            bounds = [max(-180, region.center.longitude - halfLon), max(-90, region.center.latitude - halfLat),
                      min(180, region.center.longitude + halfLon), min(90, region.center.latitude + halfLat)]
                .map { String($0) }.joined(separator: ",")
        }
        .task(id: filters.merging(["revision": String(rev)]) { _, new in new }) {
            await api.perform {
                let page = try await api.page("/routes", filters)
                if !Task.isCancelled { nearby = page.items }
            }
        }}
        else {RemoteList(path:"/routes",query:filters,revision:rev,empty:"Маршрутов пока нет"){r in Button{selected=r}label:{SummaryRow(item:r,subtitle:routeStats(r))}}}
        ActionButton("Планирование",symbol:"point.topleft.down.to.point.bottomright.curvepath"){editing=true}.padding(.horizontal)
    }.background(BikedColor.background)
        .sheet(isPresented: $showFilters) {
            NavigationStack {
                Form {
                    Picker("Сложность", selection: $difficulty) {
                        Text("Любая").tag("")
                        ForEach(["easy", "medium", "hard"], id: \.self) { Text(level($0)).tag($0) }
                    }
                    Picker("Велосипед", selection: $bikeType) {
                        Text("Любой").tag("")
                        Text("Шоссейный").tag("Road")
                        Text("Горный").tag("Mountain")
                        Text("Городской").tag("Hybrid")
                    }
                    TextField("Длина до, км", text: $limitKM).keyboardType(.decimalPad)
                    TextField("Время до, мин", text: $limitMinutes).keyboardType(.decimalPad)
                    Button("Сбросить") {
                        difficulty = ""; bikeType = ""; limitKM = ""; limitMinutes = ""
                    }
                }.navigationTitle("Фильтр маршрутов").toolbar {
                    Button("Готово") { showFilters = false }
                        .disabled((!limitKM.isEmpty && positiveNumber(limitKM) == nil) ||
                                  (!limitMinutes.isEmpty && positiveNumber(limitMinutes) == nil))
                }
            }
        }
        .sheet(isPresented:$editing){NavigationStack{RouteEditor(original:nil){rev+=1}}}
        .sheet(item:$selected){r in NavigationStack{RouteDetail(route:r,train:{id in selected=nil;train(id)},changed:{selected=nil;rev+=1})}}
    }
    private var filters: [String: String] {
        var result = ["scope": section == 2 ? "mine" : "community"]
        if !q.isEmpty { result["q"] = q }
        if !difficulty.isEmpty { result["difficulty"] = difficulty }
        if !bikeType.isEmpty { result["bike_type"] = bikeType }
        if section == 0 && !bounds.isEmpty { result["bbox"] = bounds }
        if let km = positiveNumber(limitKM) { result["max_distance_m"] = String(km * 1000) }
        if let minutes = positiveNumber(limitMinutes) { result["max_duration_s"] = String(minutes * 60) }
        return result
    }

    private func positiveNumber(_ text: String) -> Double? {
        guard let n = Double(text.replacingOccurrences(of: ",", with: ".")), n.isFinite, n > 0 else { return nil }
        return n
    }
}
func level(_ value:String)->String{["easy":"Лёгкий","medium":"Средний","hard":"Сложный"][value] ?? value}
func routeStats(_ r:Entry)->String{let km=(r.fields["plan"]?["distance_m"]?.number ?? 0)/1000;return String(format:"%.1f км",km)+" · "+level(r.text("difficulty") ?? "")}
struct RouteDetail:View {
    @EnvironmentObject var api:API;let route:Entry;let train:((Entry)->Void)?;let changed:()->Void
    @State private var confirm=false
    @State private var editing=false
    var mine:Bool{api.session?.user_id.uuidString.lowercased()==route.text("author_id")?.lowercased()}
    var body:some View{VStack(alignment:.leading,spacing:12){
        Map{MapPolyline(coordinates:coordinates(route.fields["plan"]?["line"])).stroke(BikedColor.accent,lineWidth:5)}.frame(minHeight:200)
        Text(route.text("title") ?? "").font(.title2);Text(routeStats(route));if let desc=route.text("description"){Text(desc)}
        if let train { ActionButton("Начать тренировку") { train(route) } }
        if !mine{Button(route.flag("saved") ? "Убрать из сохранённых":"Сохранить маршрут"){Task{await api.perform{_ = try await api.data("/me/saved-routes/"+route.id,route.flag("saved") ? "DELETE":"PUT");changed()}}}}
        Button(mine ? "Редактировать":"Создать свою копию"){editing=true}
        if mine{Button("Удалить маршрут",role:.destructive){confirm=true}}
    }.padding().sheet(isPresented:$editing){NavigationStack{RouteEditor(original:route,done:changed)}}
    .confirmationDialog("Удалить маршрут?",isPresented:$confirm){Button("Удалить",role:.destructive){Task{await api.perform{_ = try await api.data("/routes/"+route.id,"DELETE");changed()}}}}}
}
struct RouteEditor:View {
    @EnvironmentObject var api:API;@Environment(\.dismiss) var dismiss
    let original:Entry?;let done:()->Void
    @State private var points:[CLLocationCoordinate2D]=[]
    @State private var line:[CLLocationCoordinate2D]=[]
    @State private var title=""
    @State private var description=""
    @State private var difficulty="easy"
    @State private var visibility="private"
    @State private var bike="Road"
    @State private var search=""
    @State private var places:[Entry]=[]
    @State private var busy=false
    var body:some View{ScrollView{VStack(alignment:.leading,spacing:10){
        MapReader{proxy in Map{
            MapPolyline(coordinates:line).stroke(BikedColor.accent,lineWidth:4)
            ForEach(points.indices,id:\.self){i in Marker("\(i+1)",coordinate:points[i])}
        }.onTapGesture{location in if let p=proxy.convert(location,from:.local){points.append(p);line=[]}}}.frame(height:280)
        Text("Коснитесь карты, чтобы добавить точку").font(.footnote)
        HStack{TextField("Найти место",text:$search);Button("Найти"){Task{await api.perform{places=try await api.page("/places",["q":search]).items}}}}
        ForEach(places.indices,id:\.self){i in Button(places[i].text("label") ?? ""){if let p=places[i].fields["point"],let coord=coordinates(.array([p])).first{points.append(coord);line=[];places=[]}}}
        if !points.isEmpty{Button("Убрать последнюю точку (\(points.count))"){points.removeLast();line=[]}}
        TextField("Название маршрута",text:$title)
        TextField("Описание", text: $description, axis: .vertical)
        Picker("Велосипед",selection:$bike){Text("Шоссейный").tag("Road");Text("Горный").tag("Mountain");Text("Городской").tag("Hybrid")}
        Picker("Сложность",selection:$difficulty){ForEach(["easy","medium","hard"],id:\.self){Text(level($0)).tag($0)}}
        VisibilityPicker(value:$visibility)
        Button("Построить маршрут"){Task{await submit(save:false)}}.disabled(points.count<2 || busy)
        ActionButton("Сохранить"){Task{await submit(save:true)}}.disabled(points.count<2 || title.isEmpty || busy)
    }.padding()}.navigationTitle("Планирование").onAppear{if let r=original{title=r.text("title") ?? "";description=r.text("description") ?? "";difficulty=r.text("difficulty") ?? "easy";bike=r.text("bike_type") ?? "Road";visibility=r.text("visibility") ?? "private";points=coordinates(r.fields["plan"]?["waypoints"]);line=coordinates(r.fields["plan"]?["line"])}}}
    private func submit(save:Bool) async{busy=true;defer{busy=false};await api.perform{
        var body:[String:Any]=["waypoints":points.map {["lat":$0.latitude,"lon":$0.longitude]},"bike_type":bike]
        if !save{let plan=try await api.entry("/routes/preview","POST",body);line=coordinates(plan.fields["line"]);return}
        body["title"]=title;body["difficulty"]=difficulty;body["visibility"]=visibility
        if !description.isEmpty { body["description"] = description }
        var method="POST",path="/routes"
        if let original{path+="/"+original.id;if original.text("author_id")?.lowercased()==api.session?.user_id.uuidString.lowercased(){method="PUT"}else{path+="/copies"}}
        _ = try await api.entry(path,method,body);dismiss();done()
    }}
}


struct RoutePicker: View {
    @Environment(\.dismiss) private var dismiss
    let select: (Entry) -> Void

    var body: some View {
        NavigationStack {
            RemoteList(path: "/routes", query: ["scope": "mine"], empty: "В «Моих» пока нет маршрутов") { route in
                Button {
                    select(route)
                    dismiss()
                } label: {
                    SummaryRow(item: route, subtitle: routeStats(route))
                }
            }.navigationTitle("Выбрать маршрут").toolbar {
                Button("Закрыть") { dismiss() }
            }
        }
    }
}

struct AttachedRouteLink: View {
    @EnvironmentObject var api: API
    let id: String
    @State private var route: Entry?

    var body: some View {
        Button("Открыть маршрут") {
            Task { await api.perform { route = try await api.entry("/routes/" + id) } }
        }.sheet(item: $route) { item in
            NavigationStack {
                RouteDetail(route: item, train: nil, changed: { route = nil })
            }
        }
    }
}
