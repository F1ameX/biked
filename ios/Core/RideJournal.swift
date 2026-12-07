import Foundation

struct TrackSample: Codable, Equatable {
    let lat: Double
    let lon: Double
    let time: Date
    let altitude_m: Double?
    let segment: Int

    func distance(to other: Self) -> Double {
        let rad = Double.pi / 180
        let a = pow(sin((lat-other.lat)*rad/2), 2)
            + cos(lat*rad)*cos(other.lat*rad)*pow(sin((lon-other.lon)*rad/2), 2)
        return 12_742_000 * asin(sqrt(min(1, a)))
    }
}

struct RecordedRide: Codable, Identifiable {
    var id: UUID { client_id }
    let client_id: UUID
    let started_at: Date
    var ended_at: Date?
    let route_id: UUID?
    var track: [TrackSample] = []

    var metrics: (meters: Double, seconds: TimeInterval) {
        zip(track, track.dropFirst()).reduce(into: (0.0, 0.0)) { totals, pair in
            guard pair.0.segment == pair.1.segment else { return }
            totals.0 += pair.0.distance(to: pair.1)
            totals.1 += pair.1.time.timeIntervalSince(pair.0.time)
        }
    }
}

enum RideState: String, Codable { case idle, recording, paused }

struct RideJournal: Codable {
    private(set) var state: RideState = .idle
    private(set) var current: RecordedRide?
    private(set) var pending: [RecordedRide] = []
    private var segment = 0

    mutating func start(route: UUID?, at time: Date) {
        guard state == .idle else { return }
        current = RecordedRide(client_id: UUID(), started_at: time, route_id: route)
        segment = 0
        state = .recording
    }
    mutating func pause() {
        guard state == .recording else { return }
        state = .paused
    }
    mutating func resume() {
        guard state == .paused else { return }
        segment += 1
        state = .recording
    }
    mutating func append(lat: Double, lon: Double, at time: Date, accuracy: Double, altitude: Double?) {
        guard state == .recording, let start = current?.started_at, time >= start,
              lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return }
        guard (0...50).contains(accuracy) else {
            if current?.track.last?.segment == segment { segment += 1 }
            return
        }
        if let last = current?.track.last {
            let dt = time.timeIntervalSince(last.time)
            guard dt > 0 else { return }
            if dt > 30 && last.segment == segment { segment += 1 }
        }
        current?.track.append(TrackSample(lat: lat, lon: lon, time: time, altitude_m: altitude, segment: segment))
    }
    mutating func finish(at time: Date) throws {
        guard var ride = current, ride.track.count >= 2 else { throw JournalError.shortTrack }
        ride.ended_at = max(time, ride.track.last!.time)
        pending.append(ride)
        discardCurrent()
    }
    mutating func discardCurrent() { current = nil; state = .idle; segment = 0 }
    mutating func acknowledge(_ id: UUID) { pending.removeAll { $0.id == id } }
}
enum JournalError: LocalizedError {
    case shortTrack
    var errorDescription: String? { "Для сохранения нужны хотя бы две точки GPS." }
}
