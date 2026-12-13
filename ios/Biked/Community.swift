import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct CommunityScreen: View {
    @EnvironmentObject var api: API
    @State private var section=0
    @State private var revision=0
    @State private var creating=false
    private let names=["Публикации","Испытания","Мероприятия","Маркет"]
    private let paths=["/posts","/challenges","/events","/listings"]
    @State private var query=""
    @State private var category=""
    @State private var maxPrice = ""
    var body: some View {
        VStack(spacing:8) {
            HStack {
                NavigationLink { PeopleScreen() } label:{Image(systemName:"magnifyingglass").frame(width:44,height:44)}.accessibilityLabel("Поиск пользователей")
                Spacer();Label("Biked",systemImage:"bicycle").font(.system(size:28)).foregroundStyle(BikedColor.accent);Spacer()
                NavigationLink { ChatsScreen() } label:{Image(systemName:"bubble.left.and.bubble.right").frame(width:44,height:44)}.accessibilityLabel("Мессенджер")
            }.padding(.horizontal)
            SectionMenu(labels:names,selected:$section)
            if section>=2 {TextField("Поиск",text:$query).textFieldStyle(.roundedBorder).padding(.horizontal)}
            if section==3 {Picker("Категория",selection:$category){Text("Все").tag("");Text("Велосипеды").tag("bicycle");Text("Запчасти").tag("parts");Text("Экипировка").tag("gear")}.pickerStyle(.segmented).padding(.horizontal)}
            if section == 3 {
                TextField("Цена до, ₽", text: $maxPrice).keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder).padding(.horizontal)
            }
            RemoteList(path:paths[section],query:filters,revision:revision,empty:["Публикаций пока нет","Испытаний пока нет","Выезды пока не запланированы","Объявлений пока нет"][section]){ item in
                switch section {
                case 0: PostCard(item:item){revision += 1}
                case 1: ChallengeCard(item:item){revision += 1}
                case 2: NavigationLink {EventDetail(id:item.id)} label:{SummaryRow(item:item,subtitle:item.text("meeting_place"))}
                default: NavigationLink {ListingDetail(item:item)} label:{SummaryRow(item:item,subtitle:price(item))}
                }
            }
        }.background(BikedColor.background).foregroundStyle(BikedColor.ink)
        .safeAreaInset(edge:.bottom,alignment:.trailing){Button {creating=true} label:{ Image(systemName:"plus").font(.title2).padding(14).foregroundStyle(.white).background(BikedColor.primary,in:Circle()) }.padding(.trailing,18).accessibilityLabel(["Создать публикацию","Создать цель","Создать мероприятие","Создать объявление"][section])}
        .sheet(isPresented:$creating){CreateContent(kind:section){revision += 1}}
    }
    private var filters: [String:String] {
        var f=[String:String]();if section>=2 && !query.isEmpty {f["q"]=query};if section == 3 {
            if !category.isEmpty { f["category"] = category }
            if let amount = Double(maxPrice.replacingOccurrences(of: ",", with: ".")),
               amount.isFinite, (0...1e12).contains(amount) {
                f["max_price_minor"] = String(Int((amount * 100).rounded()))
            }
        }
        return f
    }
}
func price(_ item: Entry) -> String {String(format:"%.2f",item.number("price_minor")/100)+" "+(item.text("currency") ?? "")}
struct SummaryRow: View {
    let item:Entry;var subtitle:String?
    var body: some View { VStack(alignment:.leading,spacing:9){
        if let photo=item.strings("photos").first {PrivateImage(id:photo).frame(maxWidth:.infinity).frame(height:180).clipped()}
        Text(item.text("title") ?? item.text("display_name") ?? item.text("text") ?? "").font(.headline)
        if let subtitle {Text(subtitle).font(.subheadline)}
    }.frame(maxWidth:.infinity,alignment:.leading).padding(12).background(.white.opacity(0.65),in:RoundedRectangle(cornerRadius:16)) }
}
struct PostCard: View {
    @EnvironmentObject var api: API
    let item:Entry;let refresh:()->Void
    @State private var author=""
    var body: some View { VStack(alignment:.leading,spacing:10) {
        if let id=item.text("author_id") {NavigationLink(author.isEmpty ? "Профиль автора" : author){MemberScreen(id:id)}
            .task(id:id){author=(try? await api.entry("/users/"+id))?.text("display_name") ?? ""}}
        if !item.strings("photos").isEmpty {TabView {ForEach(item.strings("photos"),id:\.self){id in PrivateImage(id:id).clipped()}}.tabViewStyle(.page).frame(height:254)}
        Text(item.text("text") ?? "")
        if let routeID = item.text("route_id") { AttachedRouteLink(id: routeID) }
        HStack(spacing:18) {
            Button {Task{await api.perform{_ = try await api.data("/posts/"+item.id+"/like",item.flag("liked") ? "DELETE":"PUT");refresh()}}} label:{Label("\(Int(item.number("likes")))",systemImage:item.flag("liked") ? "heart.fill":"heart")}
            NavigationLink {CommentsScreen(post:item.id)} label:{Label("\(Int(item.number("comments")))",systemImage:"bubble.left")}
            Spacer();ReportButton(kind:"post",id:item.id)
        }
    }.padding(14).background(.white.opacity(0.7),in:RoundedRectangle(cornerRadius:16)) }
}
struct CommentsScreen: View {
    @EnvironmentObject var api: API;let post:String;@State private var text=""
    @State private var revision=0
    var body:some View{VStack{
        RemoteList(path:"/posts/"+post+"/comments",revision:revision,empty:"Комментариев пока нет"){item in Text(item.text("text") ?? "").frame(maxWidth:.infinity,alignment:.leading)}
        HStack{TextField("Комментарий",text:$text);Button("Отправить"){Task{await api.perform{_ = try await api.entry("/posts/"+post+"/comments","POST",["text":text]);text="";revision+=1}}}.disabled(text.isEmpty)}.padding()
    }.navigationTitle("Комментарии")}
}
struct ChallengeCard: View {
    @EnvironmentObject var api: API;let item:Entry;let refresh:()->Void
    var body:some View{VStack(alignment:.leading,spacing:10){Text(item.text("title") ?? "").font(.headline)
        ProgressView(value:min(item.number("target"),item.number("progress")),total:max(1,item.number("target")))
        Text("\(Int(item.number("progress"))) / \(Int(item.number("target"))) "+(["distance_m":"м","ride_count":"поездок","duration_s":"с"][item.text("metric") ?? ""] ?? ""))
        if !item.flag("joined"){Button("Принять участие"){Task{await api.perform{_ = try await api.data("/challenges/"+item.id+"/membership","PUT");refresh()}}}}
    }.padding(14)}
}
struct EventDetail: View {
    @EnvironmentObject var api: API
    let id: String
    @State private var item: Entry?
    @State private var revision = 0
    @State private var updatingMembership = false

    private var path: String { "/events/" + id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let item {
                Text(item.text("title") ?? "").font(.title2)
                Text(item.text("description") ?? "")
                Text(item.text("meeting_place") ?? "")
                Text(item.text("starts_at") ?? "").font(.caption)
                if let routeID = item.text("route_id") { AttachedRouteLink(id: routeID) }
                if let conditions = item.text("conditions") { Text(conditions) }

                if item.text("registration") == "open" {
                    ActionButton(item.flag("joined") ? "Отменить участие" : "Принять участие") {
                        Task { await updateMembership(joined: item.flag("joined")) }
                    }
                    .disabled(updatingMembership)
                } else {
                    Text(item.text("registration") == "ended" ? "Выезд завершён" : "Регистрация закрыта")
                        .foregroundStyle(.secondary)
                }

                Text("Участники: \(Int(item.number("participants")))").font(.headline)
                if item.flag("joined") {
                    RemoteList(path: path + "/participants", revision: revision) { member in
                        Text(member.text("display_name") ?? "")
                    }
                } else if item.text("registration") == "open" && item.number("participants") > 0 {
                    Text("Имена участников доступны после записи на выезд.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ReportButton(kind: "event", id: id)
            } else {
                ProgressView()
            }
            Spacer()
        }
        .padding()
        .task { await api.perform { item = try await api.entry(path) } }
        .navigationTitle("Мероприятие")
    }

    private func updateMembership(joined: Bool) async {
        guard !updatingMembership else { return }
        updatingMembership = true
        defer { updatingMembership = false }
        await api.perform {
            do {
                _ = try await api.data(path + "/membership", joined ? "DELETE" : "PUT")
            } catch APIError.response(409, let code) where code == "REGISTRATION_CLOSED" || code == "EVENT_CLOSED" {
                item = try await api.entry(path)
                return
            }
            item = try await api.entry(path)
            revision += 1
        }
    }
}
struct ListingDetail:View {
    @EnvironmentObject var api: API;let item:Entry;@State private var chat:Entry?
    var body:some View{ScrollView{VStack(alignment:.leading,spacing:16){
        if !item.strings("photos").isEmpty{TabView{ForEach(item.strings("photos"),id:\.self){PrivateImage(id:$0).clipped()}}.tabViewStyle(.page).frame(height:254)}
        Text(item.text("title") ?? "").font(.title);Text(price(item)).font(.title2);Text(item.text("description") ?? "");Text(item.text("location") ?? "")
        if let condition = item.text("condition") { Text(condition == "new" ? "Состояние: новое" : "Состояние: б/у") }
        ForEach(Array((item.fields["attributes"]?.array ?? []).enumerated()), id: \.offset) { _, attribute in
            if let name = attribute["name"]?.string, let value = attribute["value"]?.string {
                LabeledContent(name, value: value)
            }
        }
        if item.text("seller_id")?.lowercased() != api.session?.user_id.uuidString.lowercased(){ActionButton("Связаться с продавцом"){Task{await api.perform{chat=try await api.entry("/listings/"+item.id+"/dialog","PUT")}}}}
        ReportButton(kind:"listing",id:item.id)
    }.padding()}.navigationTitle("Маркет").sheet(item:$chat){chat in NavigationStack{Conversation(id:chat.id,name:chat.fields["peer"]?["display_name"]?.string ?? "Продавец")}}
    }
}
struct ReportButton:View{
    @EnvironmentObject var api: API;let kind:String;let id:String;@State private var open=false
    @State private var reason=""
    var body:some View{Button{open=true}label:{Image(systemName:"flag")}.accessibilityLabel("Пожаловаться").alert("Причина жалобы",isPresented:$open){TextField("Причина",text:$reason);Button("Отправить"){Task{await api.perform{_ = try await api.entry("/reports","POST",["target_type":kind,"target_id":id,"reason":reason]);reason=""}}}.disabled(reason.isEmpty);Button("Отмена",role:.cancel){}}}
}

struct CreateContent: View {
    @EnvironmentObject var api:API;@Environment(\.dismiss) var dismiss
    let kind:Int;let done:()->Void
    @State private var title=""
    @State private var detail=""
    @State private var place=""
    @State private var value=""
    @State private var category="gear"
    @State private var condition="used"
    @State private var visibility="public"
    @State private var metric="distance_m"
    @State private var busy=false
    @State private var date=Date().addingTimeInterval(86400)
    @State private var end=Date().addingTimeInterval(7*86400)
    @State private var photos:[PhotosPickerItem]=[]
    @State private var route: Entry?
    @State private var choosingRoute = false
    @State private var conditions = ""
    @State private var listingDetails = ""
    var body:some View {NavigationStack{Form{
        if kind != 0 {TextField("Название",text:$title)}
        if kind != 1 {TextField(kind==0 ? "Текст публикации":"Описание",text:$detail,axis:.vertical)}
        if kind==0 || kind==3 {PhotosPicker(selection:$photos,maxSelectionCount:8,matching:.images){Label("Фото (\(photos.count))",systemImage:"photo.on.rectangle")}}
        if kind==0 {VisibilityPicker(value:$visibility)}
        if kind == 0 || kind == 2 {
            Button(route?.text("title") ?? "Прикрепить маршрут") { choosingRoute = true }
            if route != nil { Button("Убрать маршрут") { route = nil } }
        }
        if kind == 2 { TextField("Условия участия", text: $conditions, axis: .vertical) }
        if kind == 3 { TextField("Характеристики", text: $listingDetails, axis: .vertical) }
        if kind==1 {Picker("Показатель",selection:$metric){Text("Дистанция, м").tag("distance_m");Text("Время, с").tag("duration_s");Text("Число поездок").tag("ride_count")};TextField("Цель",text:$value).keyboardType(.decimalPad);DatePicker("Начало",selection:$date);DatePicker("Окончание",selection:$end)}
        if kind==2 {DatePicker("Начало",selection:$date);TextField("Место встречи",text:$place)}
        if kind==3 {Picker("Категория",selection:$category){Text("Экипировка").tag("gear");Text("Велосипед").tag("bicycle");Text("Запчасти").tag("parts")};Picker("Состояние",selection:$condition){Text("Новое").tag("new");Text("Б/у").tag("used")};TextField("Цена, ₽",text:$value).keyboardType(.decimalPad);TextField("Город",text:$place)}
        ActionButton("Сохранить"){Task{await submit()}}.disabled(busy)
    }.sheet(isPresented: $choosingRoute) { RoutePicker { route = $0 } }.navigationTitle(["Новая публикация","Личная цель","Новый выезд","Новое объявление"][kind]).toolbar{Button("Закрыть"){dismiss()}}}}
    private func submit() async{guard !busy else{return};busy=true;defer{busy=false};await api.perform{
        var body=[String:Any]();let number=Double(value.replacingOccurrences(of:",",with:".")) ?? -1
        switch kind {
        case 0:body=["text":detail,"visibility":visibility]
        case 1:body=["title":title,"metric":metric,"target":number,"starts_at":date.ISO8601Format(),"ends_at":end.ISO8601Format()]
        case 2:body=["title":title,"description":detail,"meeting_place":place,"starts_at":date.ISO8601Format()]
        default:guard number.isFinite,number>=0,number<=1e12 else{throw APIError.response(422,"INVALID_FIELDS")};body=["title":title,"description":detail,"category":category,"condition":condition,"price_minor":Int((number*100).rounded()),"currency":"RUB","location":place]
        }
        if kind == 0 || kind == 2, let route { body["route_id"] = route.id }
        if kind == 2 && !conditions.isEmpty { body["conditions"] = conditions }
        if kind == 3 && !listingDetails.isEmpty {
            body["attributes"] = [["name": "Характеристики", "value": listingDetails]]
        }
        if kind==0 || kind==3 {var ids=[String]();for item in photos {ids.append(try await uploadPhoto(item,api:api,purpose:kind==0 ? "post":"listing"))};body["photos"]=ids}
        _ = try await api.entry(["/posts","/me/goals","/events","/listings"][kind],"POST",body);done();dismiss()
    }}
}
@MainActor func uploadPhoto(_ item:PhotosPickerItem,api:API,purpose:String) async throws -> String {
    guard let data=try await item.loadTransferable(type:Data.self),let image=UIImage(data:data),let jpeg=image.jpegData(compressionQuality:0.85) else{throw URLError(.cannotDecodeContentData)}
    let temp=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString+".jpg");try jpeg.write(to:temp);defer{try? FileManager.default.removeItem(at:temp)}
    return try await api.upload(file:temp,mime:"image/jpeg",purpose:purpose)
}
struct VisibilityPicker:View{
    @Binding var value:String
    var body:some View{Picker("Видимость",selection:$value){Text("Для всех").tag("public");Text("Подписчики").tag("followers");Text("Только я").tag("private")}}
}
