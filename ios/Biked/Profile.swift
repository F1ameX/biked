import SwiftUI
import PhotosUI
import MapKit

struct PeopleScreen:View {
    @State private var q=""
    var path="/users"; var title="Поиск пользователей"
    var body:some View{VStack{
        if path=="/users"{TextField("Имя пользователя",text:$q).textFieldStyle(.roundedBorder).padding(.horizontal)}
        RemoteList(path:path,query:q.isEmpty ? [:]:["q":q],empty:"Никого не найдено"){person in NavigationLink{MemberScreen(id:person.id)}label:{SummaryRow(item:person)}}
    }.navigationTitle(title)}
}
struct MemberScreen:View{
    @EnvironmentObject var api:API;let id:String;@State private var profile:Entry?
    @State private var chat:Entry?
    @State private var rev=0
    var body:some View{VStack(alignment:.leading,spacing:16){if let profile{
        if let avatar=profile.text("avatar_id"){PrivateImage(id:avatar).frame(width:82,height:82).clipShape(Circle())}
        Text(profile.text("display_name") ?? "").font(.title);Text(profile.text("bio") ?? "")
        Text("Подписчики: \(Int(profile.number("followers")))")
        if profile.id.lowercased() != api.session?.user_id.uuidString.lowercased() {
            ActionButton(profile.flag("followed") ? "Отписаться":"Подписаться"){Task{await api.perform{_ = try await api.data("/users/"+id+"/follow",profile.flag("followed") ? "DELETE":"PUT");rev+=1}}}
            Button("Написать сообщение"){Task{await api.perform{chat=try await api.entry("/chats","POST",["peer_id":id])}}}
            ReportButton(kind:"user",id:id)
        }
    };Spacer()}.padding().task(id:rev){await api.perform{profile=try await api.entry("/users/"+id)}}.navigationTitle("Профиль")
        .sheet(item:$chat){item in NavigationStack{Conversation(id:item.id,name:profile?.text("display_name") ?? "Диалог")}}}
}
struct ProfileScreen:View{
    @EnvironmentObject var api:API;@State private var me:Entry?
    @State private var stats:Entry?
    @State private var section=0
    @State private var rev=0
    var body:some View{VStack(alignment:.leading,spacing:12){
        if let me{VStack(alignment:.leading,spacing:8){HStack{if let avatar=me.text("avatar_id"){PrivateImage(id:avatar).frame(width:72,height:72).clipShape(Circle())};Text(me.text("display_name") ?? "").font(.title);Spacer()
            NavigationLink{SettingsScreen(profile:me){rev+=1}}label:{Image(systemName:"gearshape")}.accessibilityLabel("Настройки")}
            HStack{NavigationLink("Подписчики \(Int(me.number("followers")))"){PeopleScreen(path:"/me/followers",title:"Подписчики")};Spacer();NavigationLink("Подписки \(Int(me.number("following")))"){PeopleScreen(path:"/me/following",title:"Подписки")}}
        }.padding(.horizontal,20)}
        SectionMenu(labels:["Обзор","История","Публикации","Испытания","Выезды"],selected:$section)
        switch section{
        case 0:
            VStack(alignment:.leading,spacing:12){Text("Статистика поездок").font(.title2)
                if let stats{Text(String(format:"%.1f км",stats.number("distance_m")/1000)).font(.largeTitle);Text("Поездок: \(Int(stats.number("ride_count")))");Text("Время: "+Duration.seconds(Int(stats.number("duration_s"))).formatted(.time(pattern:.hourMinuteSecond)))}
                NavigationLink("Достижения"){RemoteList(path:"/me/achievements",empty:"Достижений пока нет"){a in SummaryRow(item:a,subtitle:a.text("earned_at"))}.navigationTitle("Достижения")}
                NavigationLink("Уведомления"){RemoteList(path:"/me/notifications",empty:"Новых уведомлений нет"){n in Text(["message":"Новое сообщение","reaction":"Реакция на публикацию","comment":"Новый комментарий","event":"Приглашение на выезд","achievement":"Достижение"][n.text("category") ?? ""] ?? "Уведомление")}.navigationTitle("Уведомления")}
            }.padding(20);Spacer()
        case 1:RemoteList(path:"/me/history",revision:rev,empty:"История пока пуста"){a in if a.text("kind")=="ride"{NavigationLink{RideDetail(id:a.id)}label:{SummaryRow(item:a,subtitle:a.text("at"))}}else{NavigationLink{EventDetail(id:a.id)}label:{SummaryRow(item:a,subtitle:a.text("at"))}}}
        case 2:RemoteList(path:"/me/posts",revision:rev){PostCard(item:$0){rev+=1}}
        case 3:RemoteList(path:"/me/challenges",revision:rev){ChallengeCard(item:$0){rev+=1}}
        default:RemoteList(path:"/me/events",revision:rev){e in NavigationLink{EventDetail(id:e.id)}label:{SummaryRow(item:e,subtitle:e.text("starts_at"))}}
        }
    }.background(BikedColor.background).task(id:rev){await api.perform{me=try await api.entry("/me");stats=try await api.entry("/me/stats")}}}
}
struct RideDetail:View {
    @EnvironmentObject var api:API;let id:String;@State private var ride:Entry?
    var body:some View{VStack{if let ride{Map{
        let points=ride.fields["track"]?.array ?? []
        let segments=Dictionary(grouping:points){$0["segment"]?.number ?? 0}
        ForEach(segments.keys.sorted(),id:\.self){key in MapPolyline(coordinates:coordinates(.array(segments[key] ?? []))).stroke(BikedColor.primary,lineWidth:4)}
    };Text(String(format:"%.2f км",ride.number("distance_m")/1000));Text(Duration.seconds(Int(ride.number("duration_s"))).formatted(.time(pattern:.hourMinuteSecond)))}else{ProgressView()}}.navigationTitle("Тренировка").task{await api.perform{ride=try await api.entry("/rides/"+id)}}}
}
struct SettingsScreen:View{
    @EnvironmentObject var api:API;@Environment(\.dismiss) var dismiss
    let profile:Entry;let changed:()->Void
    @State private var name=""
    @State private var bio=""
    @State private var visibility="public"
    @State private var confirm=false
    @State private var avatar:PhotosPickerItem?
    var body:some View{Form{Section("Информация о профиле"){TextField("Имя",text:$name);TextField("О себе",text:$bio,axis:.vertical);PhotosPicker(selection:$avatar,matching:.images){Text(avatar==nil ? "Изменить аватар":"Фото выбрано")};VisibilityPicker(value:$visibility)
        Button("Сохранить"){Task{await api.perform{var body:[String:Any]=["display_name":name,"visibility":visibility,"bio":bio];if let avatar{body["avatar_id"]=try await uploadPhoto(avatar,api:api,purpose:"avatar")};_ = try await api.entry("/me","PATCH",body);changed();dismiss()}}}}
        NavigationLink("Настройки уведомлений"){PreferencesScreen()}
        if profile.flag("moderator"){NavigationLink("Жалобы"){ModerationScreen()}}
        Button("Выйти из аккаунта",role:.destructive){confirm=true}
    }.navigationTitle("Настройки").onAppear{name=profile.text("display_name") ?? "";bio=profile.text("bio") ?? "";visibility=profile.text("visibility") ?? "public"}
    .confirmationDialog("Выйти из аккаунта?",isPresented:$confirm){Button("Выйти",role:.destructive){Task{await api.perform{try await api.logout()}}}}}
}
struct PreferencesScreen:View {
    @EnvironmentObject var api:API;@State private var values:[String:Bool]=[:]
    private let keys=["message","reaction","comment","achievement","event"], names=["Сообщения","Реакции","Комментарии","Достижения","Мероприятия"]
    var body:some View{Form{ForEach(keys.indices,id:\.self){i in Toggle(names[i],isOn:Binding(get:{values[keys[i]] ?? true},set:{values[keys[i]]=$0}))}
        Button("Сохранить"){Task{await api.perform{_ = try await api.entry("/me/notification-preferences","PUT",values)}}}.disabled(values.count != keys.count)
    }.navigationTitle("Уведомления").task{await api.perform{let p=try await api.entry("/me/notification-preferences");values=Dictionary(uniqueKeysWithValues:keys.map{($0,p.flag($0))})}}}
}
struct ModerationScreen:View{
    @EnvironmentObject var api:API;@State private var report:Entry?
    @State private var rev=0
    @State private var reason=""
    @State private var action="dismiss"
    var body:some View{RemoteList(path:"/moderation/reports",revision:rev,empty:"Открытых жалоб нет"){r in Button(r.text("reason") ?? "Жалоба"){report=r}}
        .navigationTitle("Жалобы").sheet(item:$report){r in Form{Text(r.text("reason") ?? "");TextField("Основание решения",text:$reason);Picker("Решение",selection:$action){Text("Отклонить").tag("dismiss");if r.text("target_type")=="user"{Text("Заблокировать").tag("block_account")}else{Text("Удалить материал").tag("remove_content")}}
            Button("Применить решение"){Task{await api.perform{_ = try await api.entry("/moderation/reports/"+r.id+"/decision","PUT",["action":action,"reason":reason]);report=nil;reason="";rev+=1}}}.disabled(reason.isEmpty)
        }}}
}
struct ChatsScreen:View{
    @EnvironmentObject var api:API;@State private var text=""
    @State private var rev=0
    @State private var deleting:Entry?
    var body:some View{VStack{TextField("Поиск чатов",text:$text).padding();RemoteList(path:"/chats",query:["q":text],revision:rev,empty:"Диалогов пока нет"){c in
        HStack{NavigationLink{Conversation(id:c.id,name:c.fields["peer"]?["display_name"]?.string ?? "Диалог")}label:{VStack(alignment:.leading){Text(c.fields["peer"]?["display_name"]?.string ?? "");Text(c.text("last_text") ?? "").font(.footnote)}};Spacer();Button{deleting=c}label:{Image(systemName:"trash")}.accessibilityLabel("Удалить чат")}
    }}.navigationTitle("Мессенджер").confirmationDialog("Удалить чат из списка?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){c in Button("Удалить",role:.destructive){Task{await api.perform{_ = try await api.data("/me/chats/"+c.id,"DELETE");rev+=1}}}}}
}
struct Conversation:View{
    @EnvironmentObject var api:API;let id:String;let name:String
    @State private var text=""
    @State private var rev=0
    @State private var client=UUID()
    @State private var busy=false
    @State private var photo:PhotosPickerItem?
    @State private var photoID:String?
    @State private var route: Entry?
    @State private var choosingRoute = false
    var body:some View{VStack{RemoteList(path:"/chats/"+id+"/messages",revision:rev,empty:"Сообщений пока нет"){m in VStack(alignment:.leading){if let p=m.text("photo_id"){PrivateImage(id:p).frame(width:160,height:140).clipped()};if let t=m.text("text"){Text(t)};if let routeID = m.text("route_id") { AttachedRouteLink(id: routeID) }}.padding(9).background(BikedColor.secondary.opacity(0.5),in:RoundedRectangle(cornerRadius:12)).frame(maxWidth:.infinity,alignment:m.text("sender_id")?.lowercased()==api.session?.user_id.uuidString.lowercased() ? .trailing:.leading)}
        HStack{PhotosPicker(selection:$photo,matching:.images){Image(systemName:photo==nil ? "photo":"checkmark.circle")};Button { choosingRoute = true } label: { Image(systemName: route == nil ? "map" : "map.fill") }.accessibilityLabel("Прикрепить маршрут");TextField("Сообщение",text:$text);Button("Отправить"){Task{await send()}}.disabled(busy || (text.isEmpty && photo==nil && route==nil))}.padding().disabled(busy)
        if let route {
            HStack {
                Text(route.text("title") ?? "Маршрут")
                Button("Убрать маршрут") { self.route = nil; client = UUID() }
            }.padding(.horizontal)
        }
    }.sheet(isPresented: $choosingRoute) { RoutePicker { route = $0; client = UUID() } }
    .navigationTitle(name).onChange(of:text){_,_ in client=UUID()}.onChange(of:photo){_,_ in photoID=nil;client=UUID()}
    .task{while !Task.isCancelled{do{try await Task.sleep(for:.seconds(10));rev+=1}catch{return}}}}
    func send()async{guard !busy else{return};busy=true;defer{busy=false};await api.perform{var body:[String:Any]=["client_id":client.uuidString];if !text.isEmpty{body["text"]=text};if let photo{if photoID==nil{photoID=try await uploadPhoto(photo,api:api,purpose:"chat")};body["photo_id"]=photoID}
        if let route { body["route_id"] = route.id }
        _ = try await api.entry("/chats/"+id+"/messages","POST",body);text="";photo=nil;photoID=nil;route=nil;client=UUID();rev+=1}}
}
