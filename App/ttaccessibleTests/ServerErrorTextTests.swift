//
//  ServerErrorTextTests.swift
//  ttaccessibleTests
//
//  A server's refusal is translated from its error code. The server's own text is
//  hard-coded English, and a key missing from one catalogue would be read raw.
//

import XCTest
@testable import ttaccessible

final class ServerErrorTextTests: XCTestCase {

    private let languages = ["en", "fr", "tr", "ru"]

    private func catalogue(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
        return try XCTUnwrap(Bundle(path: path), language)
    }

    func testEveryKeyIsInEveryCatalogue() throws {
        for language in languages {
            let bundle = try catalogue(language)
            for key in ServerErrorText.allKeys {
                XCTAssertNotEqual(
                    bundle.localizedString(forKey: key, value: "missing", table: nil), "missing",
                    "\(key) in \(language)"
                )
            }
        }
    }

    func testTheCommonRefusalsHaveTheirOwnText() {
        let numbers = [CMDERR_MAX_SERVER_USERS_EXCEEDED, CMDERR_MAX_CHANNEL_USERS_EXCEEDED,
                       CMDERR_SERVER_BANNED, CMDERR_CHANNEL_BANNED, CMDERR_NOT_AUTHORIZED,
                       CMDERR_INVALID_ACCOUNT].map { Int($0.rawValue) }
        let keys = numbers.compactMap(ServerErrorText.localizationKey(forErrorNumber:))
        XCTAssertEqual(Set(keys).count, numbers.count)
    }

    func testAnUnknownCodeIsLeftToTheServersText() {
        XCTAssertNil(ServerErrorText.localizationKey(forErrorNumber: 0))
        XCTAssertNil(ServerErrorText.localizationKey(forErrorNumber: 9999))
    }

    /// The permission prompts are read by the system, not by L10n.
    func testPermissionPromptsAreTranslated() throws {
        let keys = ["NSMicrophoneUsageDescription", "NSAppleEventsUsageDescription",
                    "NSAudioCaptureUsageDescription", "NSScreenCaptureUsageDescription"]
        for language in languages where language != "en" {
            let bundle = try catalogue(language)
            for key in keys {
                XCTAssertNotEqual(
                    bundle.localizedString(forKey: key, value: "missing", table: "InfoPlist"), "missing",
                    "\(key) in \(language)"
                )
            }
        }
    }
}
