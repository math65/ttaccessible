//
//  BackgroundMessageAnnouncementMode.swift
//  ttaccessible
//

import Foundation

enum BackgroundMessageAnnouncementMode: String, Codable, Identifiable, CaseIterable {
    // Picker-only choice. AppPreferences stores silence separately for older readers.
    case silent
    case nativeVoiceOver
    case systemNotification
    case macOSTextToSpeech
    case voiceOverAppleScript

    static var allCases: [BackgroundMessageAnnouncementMode] {
        [.silent, .systemNotification, .macOSTextToSpeech, .voiceOverAppleScript]
    }

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .silent:
            return "preferences.notifications.backgroundMode.silent"
        case .nativeVoiceOver:
            return "preferences.notifications.backgroundMode.nativeVoiceOver"
        case .systemNotification:
            return "preferences.notifications.backgroundMode.systemNotification"
        case .macOSTextToSpeech:
            return "preferences.notifications.backgroundMode.macOSTextToSpeech"
        case .voiceOverAppleScript:
            return "preferences.notifications.backgroundMode.voiceOverAppleScript"
        }
    }

    /// Keep all background delivery paths behind the same silence check.
    func deliver(notification: () -> Void, speech: () -> Void, voiceOver: () -> Void) {
        switch self {
        case .silent: return
        case .nativeVoiceOver, .systemNotification: notification()
        case .macOSTextToSpeech: speech()
        case .voiceOverAppleScript: voiceOver()
        }
    }

    /// Only legacy modes may be encoded in the original preferences keys.
    var normalizedForBackground: BackgroundMessageAnnouncementMode {
        switch self {
        case .nativeVoiceOver, .silent:
            return .systemNotification
        case .systemNotification, .macOSTextToSpeech, .voiceOverAppleScript:
            return self
        }
    }
}

enum BackgroundMessageAnnouncementType: String, Codable, CaseIterable, Identifiable {
    case privateMessages
    case channelMessages
    case broadcastMessages
    case sessionHistory

    var id: String { titleLocalizationKey }

    var titleLocalizationKey: String {
        switch self {
        case .privateMessages:
            return "preferences.notifications.background.privateMessages"
        case .channelMessages:
            return "preferences.notifications.background.channelMessages"
        case .broadcastMessages:
            return "preferences.notifications.background.broadcastMessages"
        case .sessionHistory:
            return "preferences.notifications.background.sessionHistory"
        }
    }

    var nativeAnnouncementLocalizationKey: String {
        switch self {
        case .privateMessages:
            return "backgroundAnnouncement.privateMessage"
        case .channelMessages:
            return "backgroundAnnouncement.channelMessage"
        case .broadcastMessages:
            return "backgroundAnnouncement.broadcastMessage"
        case .sessionHistory:
            return "notification.sessionHistory.title"
        }
    }

    var systemNotificationTitleLocalizationKey: String {
        switch self {
        case .privateMessages:
            return "notification.privateMessage.title"
        case .channelMessages:
            return "notification.channelMessage.title"
        case .broadcastMessages:
            return "notification.broadcastMessage.title"
        case .sessionHistory:
            return "notification.sessionHistory.title"
        }
    }
}

/// Incoming events reach the main queue before their session snapshot. Remember
/// which messages belonged to the background, including intentionally silent ones.
struct MessageAnnouncementRouting {
    private var backgroundIDs = Set<UUID>()

    mutating func backgroundType(for event: IncomingTextMessageEvent, isActive: Bool) -> BackgroundMessageAnnouncementType? {
        guard !isActive, backgroundIDs.insert(event.id).inserted else { return nil }
        switch event.kind {
        case .privateMessage: return .privateMessages
        case .channelMessage: return .channelMessages
        case .broadcastMessage: return .broadcastMessages
        }
    }

    func allowsNativeAnnouncement(for id: UUID, isActive: Bool) -> Bool {
        isActive && !backgroundIDs.contains(id)
    }

    mutating func finishSnapshot() {
        backgroundIDs.removeAll()
    }
}
