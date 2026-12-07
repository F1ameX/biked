import SwiftUI

@main struct BikedApp: App {
    @StateObject private var api=API()
    var body: some Scene { WindowGroup {
        Group { if let session=api.session { MainTabs(owner:session.user_id).id(session.user_id) } else { LoginScreen() } }
        .environmentObject(api).tint(BikedColor.accent).preferredColorScheme(.light)
        .alert("Biked",isPresented:Binding(get:{api.issue != nil},set:{if !$0 {api.issue=nil}})){Button("Закрыть"){api.issue=nil}} message:{Text(api.issue ?? "")}
    }}
}
struct LoginScreen: View {
    @EnvironmentObject var api: API
    @State private var login=""
    @State private var password=""; @State private var register=false
    @State private var busy=false
    var body: some View { VStack(alignment:.leading,spacing:18){
        Label("Biked",systemImage:"bicycle").font(.largeTitle).foregroundStyle(BikedColor.accent)
        Text(register ? "Регистрация" : "Вход").font(.title2)
        TextField("Логин",text:$login).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
        SecureField("Пароль",text:$password).textContentType(register ? .newPassword : .password)
        ActionButton(register ? "Зарегистрироваться" : "Войти"){Task{busy=true;defer{busy=false};await api.perform{try await api.authenticate(login,password,register:register)}}}.disabled(busy || login.isEmpty || password.isEmpty)
        Button(register ? "Уже есть аккаунт" : "Создать аккаунт"){register.toggle()}
    }.textFieldStyle(.roundedBorder).padding(24).frame(maxWidth:.infinity,maxHeight:.infinity).background(BikedColor.background) }
}
struct MainTabs: View {
    @EnvironmentObject var api: API
    @Environment(\.scenePhase) private var scene
    @StateObject var recorder: Recorder
    @State private var selected=0
    init(owner:UUID){_recorder=StateObject(wrappedValue:Recorder(owner:owner))}
    var body: some View {
        TabView(selection:$selected){
            NavigationStack{CommunityScreen()}.tabItem{Label("Главная",systemImage:"house")}.tag(0)
            NavigationStack{RoutesScreen{route in recorder.prepare(route);selected=2}}.tabItem{Label("Маршруты",systemImage:"map")}.tag(1)
            NavigationStack{RecordingScreen()}.tabItem{Label("Запись",systemImage:"record.circle")}.tag(2)
            NavigationStack{FitHome()}.tabItem{Label("Байкфит",systemImage:"figure.outdoor.cycle")}.tag(3)
            NavigationStack{ProfileScreen()}.tabItem{Label("Профиль",systemImage:"person")}.tag(4)
        }.environmentObject(recorder).task{await recorder.sync(api)}.onChange(of:scene){_,phase in if phase == .active{Task{await recorder.sync(api)}}}
        .onChange(of:recorder.issue){_,msg in if let msg {api.issue=msg;recorder.issue=nil}}
        .onDisappear{if recorder.journal.state == .recording {recorder.pause()}}
    }
}
