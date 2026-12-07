import SwiftUI

enum BikedColor {
    static let primary = Color(red:127/255.0,green:163/255.0,blue:122/255.0)
    static let ink = Color(red:90/255.0,green:75/255.0,blue:55/255.0)
    static let background = Color(red:244/255.0,green:241/255.0,blue:232/255.0)
    static let secondary = Color(red:216/255.0,green:204/255.0,blue:188/255.0)
    static let accent = Color(red:168/255.0,green:111/255.0,blue:78/255.0)
    static let error = Color(red:180/255.0,green:67/255.0,blue:62/255.0)
}
struct ActionButton: View {
    let title: String; var symbol: String?; let action: () -> Void
    init(_ title: String,symbol: String? = nil,action: @escaping () -> Void) { self.title=title;self.symbol=symbol;self.action=action }
    var body: some View { Button(action:action) { HStack { if let symbol { Image(systemName:symbol) };Text(title) }.frame(maxWidth:.infinity,minHeight:52).foregroundStyle(.white).background(BikedColor.primary,in:RoundedRectangle(cornerRadius:18)) }.buttonStyle(.plain) }
}
struct SectionMenu: View {
    let labels: [String]; @Binding var selected: Int
    var body: some View { HStack(spacing:6){ForEach(labels.indices,id:\.self){ i in
        Button { selected=i } label:{ VStack(spacing:5){ Text(labels[i]).font(.system(size:selected==i ? 17:12)).lineLimit(1).minimumScaleFactor(0.7)
            Rectangle().frame(height:2).foregroundStyle(selected==i ? BikedColor.accent : .clear)
        }}.buttonStyle(.plain).frame(maxWidth:.infinity)
    }}.padding(.horizontal,8).foregroundStyle(BikedColor.ink) }
}
struct RemoteList<Row: View>: View {
    @EnvironmentObject var api: API
    var path: String; var query: [String:String] = [:]; var revision = 0; var empty = "Пока ничего нет"
    @ViewBuilder var row: (Entry) -> Row
    @State private var items: [Entry] = []
    @State private var next: String?
    @State private var error: String?
    @State private var loading = true
    @State private var version = UUID()
    private var key: String { path+"|"+query.sorted(by:{$0.key<$1.key}).description+"|"+String(revision) }
    var body: some View {
        ScrollView { LazyVStack(alignment:.leading,spacing:12) {
            if loading && items.isEmpty { ProgressView().frame(maxWidth:.infinity) }
            else if items.isEmpty && error == nil { Text(empty).foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.vertical,32) }
            ForEach(Array(items.enumerated()),id:\.offset) { _,item in row(item) }
            if let error { Text(error).font(.footnote);Button("Повторить"){Task{await load(reset:items.isEmpty)}} }
            else if next != nil { Button("Загрузить ещё"){Task{await load(reset:false)}}.disabled(loading) }
        }.padding(.horizontal,16).padding(.vertical,8) }
        .task(id:key){await load(reset:true)}.refreshable {await load(reset:true)}
    }
    private func load(reset: Bool) async {
        guard reset || !loading else {return}
        if reset { version=UUID();items=[];next=nil }
        let request=version; loading=true;error=nil
        var q=query;if !reset { q["cursor"]=next }
        defer { if version==request {loading=false} }
        do { let page=try await api.page(path,q);guard version==request && !Task.isCancelled else{return};items.append(contentsOf:page.items);next=page.next_cursor }
        catch {if version==request && !Task.isCancelled {self.error=error.localizedDescription}}
    }
}
struct PrivateImage: View {
    let id: String; @EnvironmentObject var api: API; @State private var url: URL?
    var body: some View { AsyncImage(url:url){ phase in
        if let image=phase.image {image.resizable().scaledToFill()}
        else {Image(systemName:"photo").foregroundStyle(BikedColor.secondary)}
    }.task(id:id){do{let media=try await api.entry("/media/"+id+"/access");url=media.text("read_url").flatMap(URL.init(string:))}catch{url=nil}} }
}
