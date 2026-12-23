import SwiftUI
import XCTest
@testable import ttaccessible

@MainActor
final class BackgroundAnnouncementTests: XCTestCase {
    func testAnnouncementsPaneShowsSilentSelectionInBothLayouts() throws {
        let suite = "AnnouncementPaneTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = AppPreferencesStore(userDefaults: defaults)
        let store = root.makeNotificationsStore()
        store.updateGlobalAnnouncementMode(.silent)
        store.updateBackgroundAnnouncementMode(.silent, for: .channelMessages)
        let silent = L10n.text("preferences.notifications.backgroundMode.silent")
        for global in [true, false] {
            store.updateUseGlobalAnnouncementMode(global)
            let pane = PreferencesAnnouncementsView(notificationsStore: store, accessibilityStore: root.makeAccessibilityStore())
            let host = NSHostingView(rootView: pane)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 900),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let menus = accessibleMenus(in: host)
            let keys = global ? ["preferences.notifications.globalMode"]
                : BackgroundMessageAnnouncementType.allCases.map(\.titleLocalizationKey)
            XCTAssertEqual(menus.map(\.label), keys.map { L10n.text($0) })
            let silentKey = global ? keys[0] : BackgroundMessageAnnouncementType.channelMessages.titleLocalizationKey
            XCTAssertEqual(menus.filter { $0.value == silent }.map(\.label), [L10n.text(silentKey)])
        }
        root.flushPendingChanges()
    }

    // SwiftUI exposes virtual children, some of which implement the AppKit
    // accessibility getters without formally adopting NSAccessibilityProtocol.
    private func accessibleMenus(in element: NSObject, depth: Int = 0) -> [(label: String, value: String)] {
        guard depth < 16 else { return [] }
        func read(_ selector: Selector) -> Any? {
            guard element.responds(to: selector) else { return nil }
            return element.perform(selector)?.takeUnretainedValue()
        }
        if read(#selector(NSAccessibilityProtocol.accessibilityRole)) as? String == NSAccessibility.Role.popUpButton.rawValue {
            let label = read(#selector(NSAccessibilityProtocol.accessibilityLabel)) as? String
                ?? read(#selector(NSAccessibilityProtocol.accessibilityTitle)) as? String
            let value = read(#selector(NSAccessibilityProtocol.accessibilityValue)) as? String
            return [(label ?? "", value ?? "")]
        }
        let children = read(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [NSObject] ?? []
        return children.flatMap { accessibleMenus(in: $0, depth: depth + 1) }
    }

    func testEveryPickerChoiceWithGlobalOverrideAndRestoration() throws {
        let suite = "BackgroundAnnouncementTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = AppPreferencesStore(userDefaults: defaults)
        let pane = root.makeNotificationsStore()
        let modes = BackgroundMessageAnnouncementMode.allCases
        XCTAssertEqual(modes, [.silent, .systemNotification, .macOSTextToSpeech, .voiceOverAppleScript])
        pane.updateUseGlobalAnnouncementMode(false)
        for type in BackgroundMessageAnnouncementType.allCases {
            for mode in modes {
                pane.updateBackgroundAnnouncementMode(mode, for: type)
                XCTAssertEqual(pane.backgroundAnnouncementMode(for: type), mode)
                XCTAssertEqual(root.preferences.backgroundAnnouncementMode(for: type), mode)
                pane.updateUseGlobalAnnouncementMode(true)
                for global in modes {
                    pane.updateGlobalAnnouncementMode(global)
                    XCTAssertEqual(pane.state.globalAnnouncementMode, global)
                    XCTAssertEqual(root.preferences.backgroundAnnouncementMode(for: type), global)
                }
                pane.updateUseGlobalAnnouncementMode(false)
                XCTAssertEqual(root.preferences.backgroundAnnouncementMode(for: type), mode)
            }
        }
        pane.updateBackgroundAnnouncementMode(.silent, for: .channelMessages)
        pane.updateGlobalAnnouncementMode(.silent)
        root.flushPendingChanges()
        let restored = AppPreferencesStore(userDefaults: defaults)
        let restoredPane = restored.makeNotificationsStore()
        XCTAssertFalse(restoredPane.state.useGlobalAnnouncementMode)
        XCTAssertEqual(restoredPane.state.globalAnnouncementMode, .silent)
        XCTAssertEqual(restoredPane.backgroundAnnouncementMode(for: .channelMessages), .silent)
        XCTAssertEqual(restored.preferences.backgroundAnnouncementMode(for: .privateMessages), .voiceOverAppleScript)
        restoredPane.updateBackgroundAnnouncementMode(.macOSTextToSpeech, for: .channelMessages)
        XCTAssertEqual(restored.preferences.backgroundAnnouncementMode(for: .channelMessages), .macOSTextToSpeech)
        restored.flushPendingChanges()
    }

    func testSilenceSkipsAllServicesAndReactivationCallsOnlyTheSelectedService() {
        var prefs = AppPreferences()
        prefs.voiceOverAnnouncements.channelMessagesEnabled = false
        for global in [true, false] {
            prefs.useGlobalAnnouncementMode = global
            for type in BackgroundMessageAnnouncementType.allCases {
                for mode in BackgroundMessageAnnouncementMode.allCases {
                    if global {
                        prefs.globalBackgroundSelection = mode
                    } else {
                        prefs.setBackgroundAnnouncementMode(mode, for: type)
                    }
                    var calls: [BackgroundMessageAnnouncementMode] = []
                    prefs.backgroundAnnouncementMode(for: type).deliver {
                        calls.append(.systemNotification)
                    } speech: {
                        calls.append(.macOSTextToSpeech)
                    } voiceOver: {
                        calls.append(.voiceOverAppleScript)
                    }
                    XCTAssertEqual(calls, mode == .silent ? [] : [mode])
                    XCTAssertFalse(prefs.voiceOverAnnouncements.channelMessagesEnabled)
                }
            }
        }
    }

    func testLegacyKeysKeepTheirValuesWhileMuted() throws {
        var prefs = AppPreferences()
        prefs.useGlobalAnnouncementMode = false
        prefs.voiceOverAnnouncements.channelMessagesEnabled = false
        prefs.voiceOverAnnouncements.disabledSessionHistoryKinds = [.userLoggedIn]
        prefs.disabledSoundEvents = [.channelMessage]
        prefs.globalBackgroundSelection = .voiceOverAppleScript
        prefs.globalBackgroundSelection = .silent
        for type in BackgroundMessageAnnouncementType.allCases {
            prefs.setBackgroundAnnouncementMode(.macOSTextToSpeech, for: type)
            prefs.setBackgroundAnnouncementMode(.silent, for: type)
        }
        let data = try JSONEncoder().encode(prefs)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["channelMessages", "privateMessages", "broadcastMessages", "sessionHistory"] {
            XCTAssertEqual(object[key + "BackgroundMode"] as? String, "macOSTextToSpeech")
        }
        XCTAssertEqual(object["globalAnnouncementMode"] as? String, "voiceOverAppleScript")
        let restored = try JSONDecoder().decode(AppPreferences.self, from: data)
        XCTAssertEqual(restored.voiceOverAnnouncements, prefs.voiceOverAnnouncements)
        XCTAssertEqual(restored.disabledSoundEvents, [.channelMessage])
        XCTAssertEqual(restored.globalBackgroundSelection, .silent)
        for type in BackgroundMessageAnnouncementType.allCases {
            XCTAssertEqual(restored.backgroundAnnouncementMode(for: type), .silent)
        }
        object.removeValue(forKey: "mutedBackgroundTypes")
        object.removeValue(forKey: "globalBackgroundMuted")
        object.removeValue(forKey: "useGlobalAnnouncementMode")
        object.removeValue(forKey: "globalAnnouncementMode")
        let legacy = try JSONDecoder().decode(AppPreferences.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(legacy.useGlobalAnnouncementMode)
        XCTAssertEqual(legacy.backgroundAnnouncementMode(for: .channelMessages), .macOSTextToSpeech)
        object["channelMessagesBackgroundMode"] = "nativeVoiceOver"
        let mixed = try JSONDecoder().decode(AppPreferences.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(mixed.useGlobalAnnouncementMode)
        XCTAssertEqual(mixed.backgroundAnnouncementMode(for: .channelMessages), .systemNotification)
        XCTAssertEqual(mixed.backgroundAnnouncementMode(for: .privateMessages), .macOSTextToSpeech)
    }

    func testBackgroundMessagesCannotBeAnnouncedAgainOnActivation() {
        let cases: [(IncomingTextMessageKind, BackgroundMessageAnnouncementType)] = [
            (.privateMessage, .privateMessages), (.channelMessage, .channelMessages), (.broadcastMessage, .broadcastMessages)
        ]
        var routing = MessageAnnouncementRouting()
        for (kind, type) in cases {
            let event = IncomingTextMessageEvent(id: UUID(), kind: kind, senderName: "A", content: "Hello")
            XCTAssertEqual(routing.backgroundType(for: event, isActive: false), type)
            XCTAssertNil(routing.backgroundType(for: event, isActive: false))
            XCTAssertFalse(routing.allowsNativeAnnouncement(for: event.id, isActive: true))
            XCTAssertFalse(routing.allowsNativeAnnouncement(for: event.id, isActive: false))
            let next = IncomingTextMessageEvent(id: UUID(), kind: kind, senderName: "A", content: "Hello")
            XCTAssertNil(routing.backgroundType(for: next, isActive: true))
            XCTAssertTrue(routing.allowsNativeAnnouncement(for: next.id, isActive: true))
            XCTAssertFalse(routing.allowsNativeAnnouncement(for: next.id, isActive: false))
        }
        routing.finishSnapshot()
    }

    func testSwitchingAppsDuringBatchDropsOnlyForegroundEvents() {
        var batch = AnnouncementBatch()
        batch.append("message", foregroundOnly: true)
        batch.append("shortcut")
        batch.append("history", foregroundOnly: true)
        batch.discardForegroundEvents()
        XCTAssertEqual(batch.drain(isActive: true), "shortcut")
        batch.append("message", foregroundOnly: true)
        XCTAssertNil(batch.drain(isActive: false))
        XCTAssertNil(batch.drain(isActive: true))
        batch.append("new", foregroundOnly: true)
        batch.append("other", foregroundOnly: true)
        XCTAssertEqual(batch.drain(isActive: true), "new. other")
        XCTAssertNil(batch.drain(isActive: true))
    }

    func testHistoryCannotRepeatBackgroundMessages() {
        for kind in [SessionHistoryEntry.Kind.channelMessageReceived, .privateMessageReceived, .broadcastReceived, .userLoggedIn] {
            let entry = SessionHistoryEntry(id: UUID(), kind: kind, message: "test", timestamp: Date(), channelID: nil, userID: nil)
            XCTAssertEqual(SessionHistoryAnnouncementHelper.shouldAnnounceBackgroundHistoryEntry(entry), kind == .userLoggedIn)
            XCTAssertFalse(SessionHistoryAnnouncementHelper.shouldAnnounceBackgroundHistoryEntry(entry, disabledKinds: [.userLoggedIn]))
        }
    }
}
