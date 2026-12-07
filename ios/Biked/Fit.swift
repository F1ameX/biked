import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreTransferable
struct MovieFile:Transferable {
    let url:URL
    static var transferRepresentation:some TransferRepresentation {
        FileRepresentation(importedContentType:.movie){received in
            let ext=received.file.pathExtension
            let url=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString+"."+ext)
            try FileManager.default.copyItem(at:received.file,to:url)
            return MovieFile(url:url)
        }
    }
}
struct FitHome:View{
    var body:some View{VStack(spacing:0){NavigationLink{FitForm()}label:{HStack{Label("Байкфиттинг",systemImage:"bicycle");Spacer();Image(systemName:"chevron.right")}.padding(.horizontal,20).frame(height:47)}
        Divider();NavigationLink{FitHistory()}label:{HStack{Text("История сессий");Spacer();Image(systemName:"chevron.right")}.padding(.horizontal,20).frame(height:47)};Spacer()
    }.background(BikedColor.background).foregroundStyle(BikedColor.ink)}
}
struct FitForm:View{
    @EnvironmentObject var api:API
    @State private var height=""
    @State private var model=""
    @State private var picks:[PhotosPickerItem?]=[nil,nil]
    @State private var uploaded:[String?]=[nil,nil]
    @State private var busy=false
    @State private var result:Entry?
    @State private var client=UUID()
    @State private var secondView = "front"
    private var views: [String] { ["Сбоку", secondView == "front" ? "Спереди" : "Сзади"] }
    var body:some View{ScrollView{VStack(alignment:.leading,spacing:18){
        Text("БАЙКФИТТИНГ").font(.system(size:22,weight:.bold))
        Text("Для того, чтобы воспользоваться услугой байкфиттинга, прикрепите два видео педалирования: сбоку и спереди либо сзади. Укажите модель велосипеда и рост.")
        Picker("Ракурс второго видео", selection: $secondView) {
            Text("Спереди").tag("front")
            Text("Сзади").tag("rear")
        }.pickerStyle(.segmented)
        .onChange(of: secondView) { _, _ in
            picks[1] = nil
            uploaded[1] = nil
            client = UUID()
        }
        HStack{ForEach(views.indices,id:\.self){i in PhotosPicker(selection:$picks[i],matching:.videos){VStack{Image(systemName:picks[i]==nil ? "plus":"checkmark").font(.title);Text(views[i]).font(.caption)}.frame(maxWidth:.infinity,minHeight:100).background(BikedColor.secondary.opacity(0.5),in:RoundedRectangle(cornerRadius:16))}.accessibilityLabel(views[i]).onChange(of:picks[i]){_,_ in uploaded[i]=nil;client=UUID()}}}
        Text("Данные для байкфиттинга").font(.headline).foregroundStyle(BikedColor.accent)
        TextField("Модель велосипеда",text:$model).padding().background(.white,in:RoundedRectangle(cornerRadius:12))
        TextField("Рост, см",text:$height).keyboardType(.decimalPad).padding().background(.white,in:RoundedRectangle(cornerRadius:12))
        ActionButton(busy ? "Загрузка…" : "Начать анализ"){Task{await send()}}.disabled(busy || picks.contains(nil) || model.isEmpty || height.isEmpty)
    }.onChange(of: height) { _, _ in client = UUID() }
      .onChange(of: model) { _, _ in client = UUID() }
      .disabled(busy).padding(20)}.background(BikedColor.background).sheet(item:$result){entry in NavigationStack{FitDetail(id:entry.id)}}}
    private func send()async{guard !busy else{return};busy=true;defer{busy=false};await api.perform{
        guard let cm=Double(height.replacingOccurrences(of:",",with:".")),cm>0,cm.isFinite else{throw APIError.response(422,"INVALID_FIELDS")}
        for i in views.indices where uploaded[i]==nil{guard let file=try await picks[i]?.loadTransferable(type:MovieFile.self) else{throw URLError(.cannotDecodeContentData)}
            defer{try? FileManager.default.removeItem(at:file.url)}
            uploaded[i]=try await api.upload(file:file.url,mime:file.url.pathExtension.lowercased()=="mov" ? "video/quicktime":"video/mp4",purpose:"bikefit")
        }
        let ids=uploaded.compactMap{$0};guard ids.count==2 else{return}
        result=try await api.entry("/bike-fit/sessions","POST",["client_id":client.uuidString,"side_video_id":ids[0],"second_video_id":ids[1],"second_view":secondView,"height_cm":cm,"bike_model":model])
    }}
}
func fitStatus(_ status:String?)->String{["queued":"В очереди","processing":"Анализ видео","completed":"Анализ завершён","failed":"Ошибка анализа"][status ?? ""] ?? "Неизвестный статус"}
struct FitHistory:View{var body:some View{RemoteList(path:"/bike-fit/sessions",empty:"Сессий пока нет"){s in NavigationLink{FitDetail(id:s.id)}label:{VStack(alignment:.leading){Text(fitStatus(s.text("status")));Text(s.text("created_at") ?? "").font(.caption)}}}.navigationTitle("История сессий")}}
struct FitDetail:View{
    @EnvironmentObject var api:API;let id:String;@State private var entry:Entry?
    @State private var error:String?
    @State private var reload=0
    var body:some View{ScrollView{VStack(alignment:.leading,spacing:18){if let entry{Text(fitStatus(entry.text("status"))).font(.title2);if let r=entry.fields["result"]{Text(r["summary"]?.string ?? "");ForEach(r["recommendations"]?.array.compactMap(\.string) ?? [],id:\.self){Text($0)}};if let reason=entry.fields["failure"]?["reason"]?.string{Text(reason).foregroundStyle(BikedColor.error)}}
        if let error{Text(error);Button("Повторить"){reload+=1}}else if entry==nil || ["queued","processing"].contains(entry?.text("status") ?? ""){ProgressView()};Spacer()
    }.frame(maxWidth:.infinity,alignment:.leading).padding()}.navigationTitle("Результат").task(id:reload){error=nil;do{while !Task.isCancelled{let e=try await api.entry("/bike-fit/sessions/"+id);entry=e;if ["completed","failed"].contains(e.text("status") ?? ""){break};try await Task.sleep(for:.seconds(3))}}catch{if !Task.isCancelled{self.error=error.localizedDescription}}}}
}
