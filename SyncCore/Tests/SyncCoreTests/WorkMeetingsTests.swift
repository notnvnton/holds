import XCTest
@testable import SyncCore

/// Work meetings for the screens: Google's read replaces the device's copy
/// inside the stretch it covers, never one from each.
final class WorkMeetingsTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

    private func event(_ id: String, _ hours: Double, uid: String? = nil, answer: MyAnswer? = nil,
                       ref: Bool = false) -> TargetEvent {
        TargetEvent(id: id, interval: Interval(start: at(hours), end: at(hours + 1)), title: id,
                    ref: ref ? EventRef(calendarID: "work", eventID: id, occurrenceStart: at(hours)) : nil,
                    myAnswer: answer, externalID: uid)
    }

    private func read(_ events: [TargetEvent]) -> WorkMeetings.Read {
        WorkMeetings.Read(start: at(0), end: at(24 * 30), events: events)
    }

    func testWithoutGoogleTheDeviceStays() {
        let device = [event("a", 2, uid: "u1"), event("b", 3)]
        XCTAssertEqual(WorkMeetings.merge(device: device, google: nil).map(\.id), ["a", "b"])
    }

    func testInsideTheReadGoogleReplacesTheDeviceWhole() {
        let device = [
            event("before", -30, uid: "u0"),
            event("dev1", 2, uid: "u1", answer: .notAnswered, ref: true),
            event("dev2", 3, uid: "u2", ref: true),
            event("after", 800, uid: "u9"),
        ]
        let google = [
            event("google:g1|1", 2, uid: "u1", answer: .going),
            event("google:g3|3", 5, uid: "u3"),
        ]
        let merged = WorkMeetings.merge(device: device, google: read(google))
        XCTAssertEqual(merged.map(\.id).sorted(), ["after", "before", "dev1", "dev2", "google:g3|3"],
                       "a new meeting at Google shows at once; one only the device has stays")
        let known = try? XCTUnwrap(merged.first { $0.id == "dev1" })
        XCTAssertEqual(known?.myAnswer, .going, "Google's answer is the fresher one")
        XCTAssertEqual(known?.ref?.eventID, "dev1", "the device's copy still opens its card")
        XCTAssertNil(merged.first { $0.id == "google:g3|3" }?.ref, "nothing on the device to open yet")
    }

    func testAMeetingAcrossTheStartOfTheReadShowsOnce() {
        let device = [event("dev", -0.5, uid: "u1", ref: true)]
        let google = [event("google:g|1", -0.5, uid: "u1")]
        let merged = WorkMeetings.merge(device: device, google: read(google))
        XCTAssertEqual(merged.map(\.id), ["dev"])
    }

    func testAnOldReadGivesWayToTheDevice() {
        let device = [event("dev", 2, uid: "u1", ref: true)]
        let google = WorkMeetings.Read(start: at(0), end: at(24), readAt: at(-1),
                                       events: [event("google:g|1", 5, uid: "u1")])
        XCTAssertEqual(WorkMeetings.merge(device: device, google: google, now: at(-1) + 19 * 60).map(\.id).sorted(),
                       ["google:g|1"])
        XCTAssertEqual(WorkMeetings.merge(device: device, google: google, now: at(-1) + 21 * 60).map(\.id), ["dev"],
                       "paused or a long timer: the device is fresher")
    }

    func testTheWidgetGetsTodayAndTomorrowOnly() throws {
        let google = WorkMeetings.Read(start: at(-2), end: at(24 * 30), readAt: at(-1), events: [
            event("google:a|1", 1, uid: "u1", answer: .notGoing),
            event("google:b|2", 60, uid: "u2"),
        ])
        let stored = try XCTUnwrap(StoredMeetings(google, from: at(0), to: at(48)))
        let back = try JSONDecoder().decode(StoredMeetings.self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(back, stored)
        let read = back.read
        XCTAssertEqual(read.start, at(0))
        XCTAssertEqual(read.end, at(48))
        XCTAssertEqual(read.readAt, at(-1))
        XCTAssertEqual(read.events.map(\.id), ["google:a|1"])
        XCTAssertEqual(read.events.first?.myAnswer, .notGoing)
        XCTAssertEqual(read.events.first?.externalID, "u1")
        XCTAssertNil(StoredMeetings(google, from: at(24 * 31), to: at(24 * 32)))
    }

    func testTheWidgetGetsThePlacesToo() throws {
        let home = WorkPlace(kind: .home, name: "", start: at(0), end: at(24), isAllDay: true)
        let later = WorkPlace(kind: .office, name: "Main", start: at(24 * 40), end: at(24 * 40 + 3), isAllDay: false)
        let google = WorkMeetings.Read(start: at(-2), end: at(24 * 60), readAt: at(-1), events: [], places: [home, later])
        let stored = try XCTUnwrap(StoredMeetings(google, from: at(0), to: at(48)))
        let back = try JSONDecoder().decode(StoredMeetings.self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(back.read.places, [home], "today and tomorrow only")
        XCTAssertEqual(google.freshPlaces(now: at(-1) + 21 * 60), [home, later],
                       "places outlast the meetings: the device has none to fall back on")
        XCTAssertEqual(google.freshPlaces(now: at(23)), [home, later])
        XCTAssertEqual(google.freshPlaces(now: at(24)), [], "a day after the read, none")
    }

    func testAFileFromAnOlderHoldsStillReads() throws {
        let google = WorkMeetings.Read(start: at(0), end: at(48), readAt: at(-1), events: [event("google:a|1", 1, uid: "u1")])
        let stored = try XCTUnwrap(StoredMeetings(google, from: at(0), to: at(48)))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(stored)) as? [String: Any])
        json["places"] = nil
        let back = try JSONDecoder().decode(StoredMeetings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.read.events.map(\.id), ["google:a|1"])
        XCTAssertEqual(back.read.places, [])
    }

    func testAMeetingJustMadeOnTheDeviceShowsBeforeGoogleHasIt() {
        let device = [event("new", 4, uid: "fresh", ref: true), event("moved", 6, uid: "u1", ref: true),
                      event("noUID", 7, ref: true)]
        let google = [event("google:m|1", 9, uid: "u1")]
        let merged = WorkMeetings.merge(device: device, google: read(google))
        XCTAssertEqual(merged.map(\.id).sorted(), ["google:m|1", "new"],
                       "moved at Google: only Google's time; no UID: can't be told apart, Google's read wins")
    }

    func testTheSameUIDAtAnotherTimeIsAnotherOccurrence() {
        let device = [event("dev", 2, uid: "series", ref: true)]
        let google = [event("google:s|1", 2, uid: "series"), event("google:s|2", 26, uid: "series")]
        let merged = WorkMeetings.merge(device: device, google: read(google))
        XCTAssertEqual(merged.map(\.id).sorted(), ["dev", "google:s|2"])
    }
}
