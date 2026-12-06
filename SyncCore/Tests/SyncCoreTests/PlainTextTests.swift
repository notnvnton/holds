import XCTest
@testable import SyncCore

/// A meeting's description from Google, as the card shows it.
final class PlainTextTests: XCTestCase {
    func testHTMLBecomesLines() {
        let html = "<p>Agenda:</p><ul><li>Budget</li><li>Q&amp;A</li></ul>Bring&nbsp;notes<br>Room 4"
        XCTAssertEqual(PlainText.fromHTML(html), "Agenda:\n\n• Budget\n• Q&A\nBring notes\nRoom 4")
    }

    func testLinksKeepTheirAddress() {
        let html = #"Doc: <a href="https://example.com/doc?a=1&amp;b=2">plan</a>, <a href="https://example.com">https://example.com</a>"#
        XCTAssertEqual(PlainText.fromHTML(html), "Doc: plan (https://example.com/doc?a=1&b=2), https://example.com")
    }

    func testPlainTextStaysAsItIs() {
        XCTAssertEqual(PlainText.fromHTML("  a < b & c > d\nnext  "), "a < b & c > d\nnext")
    }

    func testEscapedTagsAreNotTakenForTags() {
        XCTAssertEqual(PlainText.fromHTML("<b>x</b> &lt;i&gt; &#233;&#x1F600;"), "x <i> é😀")
    }

    func testOnlyMeetingsFromGoogleWithoutACopyAskGoogle() {
        let span = Interval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3600))
        let google = DayItem(kind: .work, title: "Sync", interval: span, isAllDay: false, eventID: "google:abc|0")
        XCTAssertTrue(google.isGoogleOnly)
        XCTAssertTrue(google.hasDetails)
        let device = DayItem(kind: .work, title: "Sync", interval: span, isAllDay: false, eventID: "E1|0")
        XCTAssertFalse(device.isGoogleOnly)
        XCTAssertFalse(device.hasDetails)
    }
}
