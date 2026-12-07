import XCTest
@testable import BikedCore

final class RideJournalTests: XCTestCase {
    func testPauseRecoveryAndRetry() throws {
        let start = Date()
        var j = RideJournal()
        j.start(route: nil, at: start)
        func point(_ lat: Double, _ t: Double) {
            j.append(lat: lat, lon: 80, at: start.addingTimeInterval(t), accuracy: 10, altitude: nil)
        }
        point(55, 1); point(55.001, 11)
        j.pause(); point(58, 12); j.resume(); point(56, 20); point(56.001, 30)
        try j.finish(at: start.addingTimeInterval(31))
        let restored = try JSONDecoder().decode(RideJournal.self, from: JSONEncoder().encode(j))
        let ride = try XCTUnwrap(restored.pending.first)
        XCTAssertEqual(ride.metrics.meters, 222.39, accuracy: 1)
        XCTAssertEqual(ride.metrics.seconds, 20)
        XCTAssertEqual(ride.id, j.pending[0].id)
        j.acknowledge(ride.id); XCTAssertTrue(j.pending.isEmpty)
    }
    func testSignalGapAndShortTrack() throws {
        var j = RideJournal(); let t = Date(); j.start(route: nil, at: t)
        XCTAssertThrowsError(try j.finish(at: t))
        j.append(lat: 55, lon: 80, at: t, accuracy: 5, altitude: nil)
        j.append(lat: 56, lon: 80, at: t.addingTimeInterval(50), accuracy: 5, altitude: nil)
        XCTAssertEqual(j.current?.metrics.meters, 0)
    }
}
