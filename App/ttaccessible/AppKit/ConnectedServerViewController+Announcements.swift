//
//  ConnectedServerViewController+Announcements.swift
//  ttaccessible
//

import AppKit

/// Only incoming messages and history belong exclusively to the foreground.
/// Keep unrelated feedback (e.g. keyboard shortcuts) in the same 300 ms batch.
struct AnnouncementBatch {
    private var entries: [(text: String, foregroundOnly: Bool)] = []

    mutating func append(_ text: String, foregroundOnly: Bool = false) {
        entries.append((text, foregroundOnly))
    }

    mutating func discardForegroundEvents() {
        entries.removeAll { $0.foregroundOnly }
    }

    mutating func drain(isActive: Bool) -> String? {
        if !isActive { discardForegroundEvents() }
        guard !entries.isEmpty else { return nil }
        defer { entries.removeAll() }
        return entries.map(\.text).joined(separator: ". ")
    }
}

extension ConnectedServerViewController {
    func announceChannelChangeIfNeeded(previousChannelID: Int32, newChannelID: Int32) {
        guard previousChannelID != 0, previousChannelID != newChannelID else {
            return
        }

        if newChannelID > 0 {
            announce(L10n.text("connectedServer.accessibility.channelChanged"))
        } else {
            announce(L10n.text("connectedServer.accessibility.channelLeft"))
        }
    }

    func announceNewChannelMessageIfNeeded(
        previousSession: ConnectedServerSession,
        newSession: ConnectedServerSession,
        preserveSelection: Bool
    ) {
        guard preferencesStore.preferences.voiceOverAnnouncements.channelMessagesEnabled else {
            lastAnnouncedChannelMessageID = newSession.channelChatHistory.last?.id
            return
        }

        guard preserveSelection else {
            lastAnnouncedChannelMessageID = newSession.channelChatHistory.last?.id
            return
        }

        let previousCount = previousSession.channelChatHistory.count
        let newCount = newSession.channelChatHistory.count

        guard newCount > previousCount else {
            lastAnnouncedChannelMessageID = newSession.channelChatHistory.last?.id
            return
        }

        let appendedMessages = newSession.channelChatHistory.suffix(newCount - previousCount)
        guard let latestIncomingMessage = appendedMessages.reversed().first(where: { $0.isOwnMessage == false }) else {
            lastAnnouncedChannelMessageID = newSession.channelChatHistory.last?.id
            return
        }

        guard connectionController.messageAnnouncements.allowsNativeAnnouncement(for: latestIncomingMessage.id, isActive: NSApp.isActive),
              latestIncomingMessage.id != lastAnnouncedChannelMessageID else {
            lastAnnouncedChannelMessageID = newSession.channelChatHistory.last?.id
            return
        }

        let isCurrentChannelChatVisible = isViewLoaded
            && view.window?.isVisible == true
            && newSession.currentChannelID == latestIncomingMessage.channelID

        let announcementKey = isCurrentChannelChatVisible
            ? "connectedServer.chat.accessibility.messageSpoken"
            : "connectedServer.chat.accessibility.newMessage"

        announce(
            L10n.format(
                announcementKey,
                latestIncomingMessage.senderDisplayName,
                latestIncomingMessage.message
            ),
            foregroundOnly: true
        )
        lastAnnouncedChannelMessageID = latestIncomingMessage.id
    }

    func announceNewHistoryEntryIfNeeded(previousSession: ConnectedServerSession, newSession: ConnectedServerSession) {
        let announcements = preferencesStore.preferences.voiceOverAnnouncements
        guard announcements.sessionHistoryEnabled else {
            lastAnnouncedHistoryEntryID = newSession.sessionHistory.last?.id
            return
        }

        let disabledKinds = announcements.disabledSessionHistoryKinds

        guard let latestEntry = SessionHistoryAnnouncementHelper.latestAppendedEntry(
            previous: previousSession.sessionHistory,
            current: newSession.sessionHistory,
            filter: { entry in
                SessionHistoryAnnouncementHelper.shouldAnnounceForegroundHistoryEntry(
                    entry,
                    broadcastMessagesEnabled: announcements.broadcastMessagesEnabled,
                    disabledKinds: disabledKinds
                )
            }
        ) else {
            lastAnnouncedHistoryEntryID = newSession.sessionHistory.last?.id
            return
        }

        guard connectionController.messageAnnouncements.allowsNativeAnnouncement(for: latestEntry.id, isActive: NSApp.isActive),
              latestEntry.id != lastAnnouncedHistoryEntryID else {
            lastAnnouncedHistoryEntryID = newSession.sessionHistory.last?.id
            return
        }

        announce(latestEntry.message, foregroundOnly: true)
        lastAnnouncedHistoryEntryID = latestEntry.id
    }

    func announce(_ message: String, foregroundOnly: Bool = false) {
        pendingAnnouncements.append(message, foregroundOnly: foregroundOnly)
        scheduleAnnouncementFlush()
    }

    func scheduleAnnouncementFlush() {
        guard announcementTimer == nil else { return }
        announcementTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            self?.flushAnnouncements()
        }
    }

    func flushAnnouncements() {
        announcementTimer = nil
        guard let combined = pendingAnnouncements.drain(isActive: NSApp.isActive) else { return }
        postAnnouncement(combined)
    }

    /// Speaks at once, skipping the 0.3 s batching `announce` waits out. For the direct
    /// answer to a key the user just pressed — the microphone toggle — where that wait put
    /// the speech after the toggle's own sound instead of with it.
    func announceNow(_ message: String) {
        postAnnouncement(message)
    }

    private func postAnnouncement(_ message: String) {
        let accessibilityElement = NSApp.accessibilityWindow() ?? view.window ?? view
        NSAccessibility.post(
            element: accessibilityElement,
            notification: .announcementRequested,
            userInfo: [
                NSAccessibility.NotificationUserInfoKey.announcement: message,
                NSAccessibility.NotificationUserInfoKey.priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}
