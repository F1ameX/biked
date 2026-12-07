import SwiftUI
import CoreLocation
import MapKit

@MainActor final class Recorder: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var journal = RideJournal()
    @Published var location: CLLocationCoordinate2D?
    @Published var speed = 0.0
    @Published var issue: String?
    @Published var synchronizing = false
    @Published private(set) var plannedLine: [CLLocationCoordinate2D] = []
    @Published private(set) var plannedTitle: String?
    private var plannedRoute: UUID?

    func prepare(_ route: Entry) {
        guard journal.state == .idle else {
            issue = "Сначала завершите текущую тренировку."
            return
        }
        plannedRoute = UUID(uuidString: route.id)
        plannedTitle = route.text("title")
        plannedLine = coordinates(route.fields["plan"]?["line"])
    }
    private let manager = CLLocationManager()
    private let file: URL
    private let owner: UUID
    private var waitingForPermission = false
    private var ready = true

    init(owner: UUID) {
        self.owner = owner
        file = URL.applicationSupportDirectory.appending(path: "Biked/\(owner.uuidString)/rides.json")
        super.init()
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:file.path) {
                journal = try JSONDecoder().decode(RideJournal.self,from:Data(contentsOf:file))
                if journal.state == .recording { journal.pause(); try persist() }
            }
        } catch { ready = false; issue = error.localizedDescription }
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        manager.pausesLocationUpdatesAutomatically = false
    }
    private func persist() throws {
        try JSONEncoder().encode(journal).write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    private func change(_ update: (inout RideJournal) throws -> Void) {
        guard ready else { return }
        let previous = journal
        do { try update(&journal); try persist() } catch { journal = previous; issue = error.localizedDescription }
    }
    func start() {
        guard ready else { return }
        switch manager.authorizationStatus {
        case .notDetermined: waitingForPermission = true; manager.requestWhenInUseAuthorization(); return
        case .authorizedWhenInUse, .authorizedAlways: break
        default: issue = "Разрешите Biked доступ к геопозиции в настройках iPhone."; return
        }
        let route = plannedRoute
        change { if $0.state == .paused { $0.resume() } else { $0.start(route:route,at:Date()) } }
        if journal.state == .recording { manager.allowsBackgroundLocationUpdates = true; manager.showsBackgroundLocationIndicator = true; manager.startUpdatingLocation() }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if waitingForPermission && manager.authorizationStatus != .notDetermined { waitingForPermission = false; start() }
        if journal.state == .recording && [.restricted,.denied].contains(manager.authorizationStatus) { pause(); issue = "Запись приостановлена. Доступ к GPS отключён." }
    }
    func locationManager(_ manager: CLLocationManager,didUpdateLocations locations: [CLLocation]) {
        guard journal.state == .recording else { return }
        if let latest = locations.last { location = latest.coordinate; speed = max(0,latest.speed) }
        change { state in
            for p in locations {
                state.append(lat:p.coordinate.latitude,lon:p.coordinate.longitude,at:p.timestamp,accuracy:p.horizontalAccuracy,altitude:p.verticalAccuracy >= 0 ? p.altitude : nil)
            }
        }
    }
    func locationManager(_ manager: CLLocationManager,didFailWithError error: Error) {
        if journal.state == .recording { change { $0.append(lat:0,lon:0,at:Date(),accuracy:-1,altitude:nil) } }
        issue = error.localizedDescription
    }
    func pause() { change { $0.pause() }; manager.stopUpdatingLocation(); speed = 0 }
    func finish() { change { try $0.finish(at:Date()) }; if journal.state == .idle { manager.stopUpdatingLocation(); plannedRoute = nil; plannedTitle = nil; plannedLine = []; speed = 0 } }
    func discard() { change { $0.discardCurrent() }; manager.stopUpdatingLocation(); plannedRoute = nil; plannedTitle = nil; plannedLine = [] }
    func sync(_ api: API) async {
        guard ready, !synchronizing, api.session?.user_id == owner else { return }
        synchronizing = true; defer { synchronizing = false }
        let encoder = JSONEncoder()
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        encoder.dateEncodingStrategy = .custom { date, e in
            var container = e.singleValueContainer()
            try container.encode(date.formatted(format))
        }
        for ride in journal.pending {
            guard api.session?.user_id == owner else { return }
            do { _ = try await api.data("/rides","POST",bytes:encoder.encode(ride)); change { $0.acknowledge(ride.id) } }
            catch { issue = "Поездка сохранена на iPhone. \(error.localizedDescription)"; return }
        }
    }
}

struct RecordingScreen: View {
    @EnvironmentObject var recorder: Recorder
    @EnvironmentObject var api: API
    @State private var expanded = false
    @State private var confirmDiscard = false
    @State private var position: MapCameraPosition = .userLocation(fallback:.automatic)
    var body: some View {
        ZStack(alignment:.bottom) {
            Map(position:$position) {
                UserAnnotation()
                if !recorder.plannedLine.isEmpty {
                    MapPolyline(coordinates: recorder.plannedLine)
                        .stroke(BikedColor.primary, style: StrokeStyle(lineWidth: 5, dash: [9, 5]))
                }
                if let points = recorder.journal.current?.track {
                    let groups = Dictionary(grouping:points,by:\.segment)
                    ForEach(groups.keys.sorted(),id:\.self) { key in
                        MapPolyline(coordinates:(groups[key] ?? []).map { .init(latitude:$0.lat,longitude:$0.lon) }).stroke(BikedColor.accent,lineWidth:4)
                    }
                }
            }.ignoresSafeArea(edges:.top)
                .task(id: recorder.plannedLine.map { "\($0.latitude),\($0.longitude)" }) {
                    guard !recorder.plannedLine.isEmpty else { return }
                    let rect = recorder.plannedLine.map(MKMapPoint.init).reduce(MKMapRect.null) { rect, point in
                        rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
                    }
                    position = .rect(rect.insetBy(dx: -max(300, rect.width * 0.2),
                                                 dy: -max(300, rect.height * 0.3)))
                }
            VStack(spacing:12) {
                if let title = recorder.plannedTitle {
                    Label(title, systemImage: "map").accessibilityIdentifier("planned-route")
                }
                Button { expanded.toggle() } label: { Capsule().fill(BikedColor.secondary).frame(width:42,height:5).frame(height:24) }.accessibilityLabel("Показатели тренировки")
                HStack {
                    metric("Время",Duration.seconds(Int(recorder.journal.current?.metrics.seconds ?? 0)).formatted(.time(pattern:.hourMinuteSecond)))
                    metric("Расстояние",String(format:"%.2f км",(recorder.journal.current?.metrics.meters ?? 0)/1000))
                    metric("Скорость",String(format:"%.1f км/ч",recorder.speed*3.6))
                }
                if expanded { Text("Точки GPS: \(recorder.journal.current?.track.count ?? 0)").font(.footnote) }
                HStack {
                    if recorder.journal.state == .recording { ActionButton("Пауза",symbol:"pause.fill") { recorder.pause() } }
                    else { ActionButton(recorder.journal.state == .idle ? "Старт" : "Продолжить",symbol:"play.fill") { recorder.start() } }
                    if recorder.journal.state != .idle {
                        ActionButton("Завершить",symbol:"stop.fill") { recorder.finish(); Task { await recorder.sync(api) } }
                        if recorder.journal.state == .paused { Button(role:.destructive) { confirmDiscard = true } label: { Image(systemName:"trash") }.accessibilityLabel("Сбросить запись") }
                    }
                }
                if !recorder.journal.pending.isEmpty {
                    Button("Синхронизировать (\(recorder.journal.pending.count))") { Task { await recorder.sync(api) } }.disabled(recorder.synchronizing)
                }
            }.padding(16).background(BikedColor.background,in:RoundedRectangle(cornerRadius:26)).padding(.horizontal,5)
        }.confirmationDialog("Удалить текущую запись?",isPresented:$confirmDiscard){Button("Удалить",role:.destructive){recorder.discard()}}
    }
    func metric(_ label: String,_ value: String) -> some View { VStack { Text(value).monospacedDigit().font(.headline); Text(label).font(.caption) }.frame(maxWidth:.infinity) }
}
