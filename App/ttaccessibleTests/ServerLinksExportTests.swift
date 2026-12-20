import XCTest
@testable import ttaccessible

final class ServerLinksExportTests: XCTestCase {
    private func record(name: String, channel: String = "") -> SavedServerRecord {
        SavedServerRecord(id: UUID(), name: name, host: "tt.example.org", tcpPort: 10333, udpPort: 10333,
                          encrypted: false, nickname: "", username: "user", initialChannelPath: channel)
    }

    func testLinkRoundTripsReservedCharacters() throws {
        let link = record(name: "A", channel: "/a b&c/").generateLink(
            password: "p&w=1+2#x?", channelPath: "/a b&c/", channelPassword: "c&d")
        let items = try XCTUnwrap(URLComponents(string: link)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(value("password"), "p&w=1+2#x?")
        XCTAssertEqual(value("channel"), "/a b&c/")
        XCTAssertEqual(value("chanpasswd"), "c&d")
        XCTAssertEqual(value("username"), "user")
    }

    func testHTMLHasOneEscapedLinkPerServer() {
        let data = TTFileService().generateServerLinksHTML(
            entries: [(record(name: "<Bob & \"Co\">"), "", ""), (record(name: "Two"), "pw", "")],
            title: "Links", languageCode: "en")
        let html = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(html.components(separatedBy: "<a href=\"tt://").count - 1, 2)
        XCTAssertTrue(html.contains("&lt;Bob &amp; &quot;Co&quot;&gt;</a>"))
        XCTAssertFalse(html.contains("<Bob"))
        XCTAssertTrue(html.contains("<html lang=\"en\">"))
    }
}
