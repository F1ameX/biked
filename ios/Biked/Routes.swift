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
    let train:(String)->Void
    @State private var section=0,q="",difficulty="",editing=false,rev=0
    @State private var camera:MapCameraPosition = .userLocation(fallback:.automatic)
    @State private var nearby:[Entry]=[]
    @State private var selected:Entry?
    var body:some View{VStack(spacing:8){
        HStack{Image(systemName:"magnifyingglass");TextField("Поиск маршрутов",text:$q);Menu{Button("Любая сложность"){difficulty=""};ForEach(["easy","medium","hard"],id:\.self){d in Button(level(d)){difficulty=d}}}label:{Image(systemName:"slider.horizontal.3")}}.padding(10).background(.thinMaterial,in:Capsule()).padding(.horizontal)
        SectionMenu(labels:["Карта","Сообщества","Мои"],selected:$section)
        if section==0 {Map(position:$camera){UserAnnotation();ForEach(nearby){route in
            let line=coordinates(route.fields["plan"]?["line"]);MapPolyline(coordinates:line).stroke(BikedColor.primary,lineWidth:3)
            if let p=line.first {Annotation(route.text("title") ?? "",coordinate:p){Button{selected=route}label:{Image(systemName:"bicycle.circle.fill").font(.title2)}}}
        }}.task(id:q+difficulty+String(rev)){await api.perform{nearby=try await api.page("/routes",filters).items}}}
        else {RemoteList(path:"/routes",query:filters,revision:rev,empty:"Маршрутов пока нет"){r in Button{selected=r}label:{SummaryRow(item:r,subtitle:routeStats(r))}}}
        ActionButton("Планирование",symbol:"point.topleft.down.to.point.bottomright.curvepath"){editing=true}.padding(.horizontal)
    }.background(BikedColor.background).sheet(isPresented:$editing){NavigationStack{RouteEditor(original:nil){rev+=1}}}
        .sheet(item:$selected){r in NavigationStack{RouteDetail(route:r,train:{id in selected=nil;train(id)},changed:{selected=nil;rev+=1})}}
    }
    private var filters:[String:String]{var f=["scope":section==2 ? "mine":"community"];if !q.isEmpty{f["q"]=q};if !difficulty.isEmpty{f["difficulty"]=difficulty};return f}
}
func level(_ value:String)->String{["easy":"Лёгкий","medium":"Средний","hard":"Сложный"][value] ?? value}
func routeStats(_ r:Entry)->String{let km=(r.fields["plan"]?["distance_m"]?.number ?? 0)/1000;return String(format:"%.1f км",km)+" · "+level(r.text("difficulty") ?? "")}
struct RouteDetail:View {
    @EnvironmentObject var api:API;let route:Entry;let train:(String)->Void;let changed:()->Void
    @State private var confirm=false,editing=false
    var mine:Bool{api.session?.user_id.uuidString.lowercased()==route.text("author_id")?.lowercased()}
    var body:some View{VStack(alignment:.leading,spacing:12){
        Map{MapPolyline(coordinates:coordinates(route.fields["plan"]?["line"])).stroke(BikedColor.accent,lineWidth:5)}.frame(minHeight:200)
        Text(route.text("title") ?? "").font(.title2);Text(routeStats(route));if let desc=route.text("description"){Text(desc)}
        ActionButton("Начать тренировку"){train(route.id)}
        if !mine{Button(route.flag("saved") ? "Убрать из сохранённых":"Сохранить маршрут"){Task{await api.perform{_ = try await api.data("/me/saved-routes/"+route.id,route.flag("saved") ? "DELETE":"PUT");changed()}}}}
        Button(mine ? "Редактировать":"Создать свою копию"){editing=true}
        if mine{Button("Удалить маршрут",role:.destructive){confirm=true}}
    }.padding().sheet(isPresented:$editing){NavigationStack{RouteEditor(original:route,done:changed)}}
    .confirmationDialog("Удалить маршрут?",isPresented:$confirm){Button("Удалить",role:.destructive){Task{await api.perform{_ = try await api.data("/routes/"+route.id,"DELETE");changed()}}}}}
}
struct RouteEditor:View {
    @EnvironmentObject var api:API;@Environment(\.dismiss) var dismiss
    let original:Entry?;let done:()->Void
    @State private var points:[CLLocationCoordinate2D]=[],line:[CLLocationCoordinate2D]=[]
    @State private var title="",difficulty="easy",visibility="private",bike="Road",search="",places:[Entry]=[],busy=false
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
        Picker("Велосипед",selection:$bike){Text("Шоссейный").tag("Road");Text("Горный").tag("Mountain");Text("Городской").tag("Hybrid")}
        Picker("Сложность",selection:$difficulty){ForEach(["easy","medium","hard"],id:\.self){Text(level($0)).tag($0)}}
        VisibilityPicker(value:$visibility)
        Button("Построить маршрут"){Task{await submit(save:false)}}.disabled(points.count<2 || busy)
        ActionButton("Сохранить"){Task{await submit(save:true)}}.disabled(points.count<2 || title.isEmpty || busy)
    }.padding()}.navigationTitle("Планирование").onAppear{if let r=original{title=r.text("title") ?? "";difficulty=r.text("difficulty") ?? "easy";bike=r.text("bike_type") ?? "Road";visibility=r.text("visibility") ?? "private";points=coordinates(r.fields["plan"]?["waypoints"]);line=coordinates(r.fields["plan"]?["line"])}}}
    private func submit(save:Bool) async{busy=true;defer{busy=false};await api.perform{
        var body:[String:Any]=["waypoints":points.map {["lat":$0.latitude,"lon":$0.longitude]},"bike_type":bike]
        if !save{let plan=try await api.entry("/routes/preview","POST",body);line=coordinates(plan.fields["line"]);return}
        body["title"]=title;body["difficulty"]=difficulty;body["visibility"]=visibility
        var method="POST",path="/routes"
        if let original{path+="/"+original.id;if original.text("author_id")?.lowercased()==api.session?.user_id.uuidString.lowercased(){method="PUT"}else{path+="/copies"}}
        _ = try await api.entry(path,method,body);dismiss();done()
    }}
}
