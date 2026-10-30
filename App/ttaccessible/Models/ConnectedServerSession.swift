//
//  ConnectedServerSession.swift
//  ttaccessible
//
//  Created by Mathieu Martin on 17/03/2026.
//

import Foundation

struct ConnectedServerUser: Equatable, Identifiable {
    let id: Int32
    let username: String
    let nickname: String
    let channelID: Int32
    let statusMode: TeamTalkStatusMode
    let statusMessage: String
    let gender: TeamTalkGender
    let isCurrentUser: Bool
    let isAdministrator: Bool
    let isChannelOperator: Bool
    let isTalking: Bool
    let isMuted: Bool
    let isMediaFileMuted: Bool
    let isStreamingMediaFileVideo: Bool
    let isAway: Bool
    let isQuestion: Bool
    let ipAddress: String
    let clientName: String
    let clientVersion: String
    let volumeVoice: Int32
    let volumeMediaFile: Int32
    let subscriptionStates: [UserSubscriptionOption: Bool]
    let channelPathComponents: [String]
    /// Which of the two names to show — the user's preference, captured when the
    /// snapshot was built so every consumer of `displayName` (rows, mixer strips,
    /// dialogs) agrees with the chat and the announcements.
    let nameDisplayStyle: AppPreferences.UserNameDisplayStyle

    /// `nickname` and `username` are the raw values from the server; this is the
    /// one to show. Never empty — see `UserNameDisplayStyle.displayName`.
    var displayName: String {
        nameDisplayStyle.displayName(nickname: nickname, username: username, userID: id)
    }

    /// Stands in for a user who has neither nickname nor account name — an
    /// anonymous login, which servers may allow. Without it the row is an empty
    /// string: VoiceOver reads the separator and the status, and the person is
    /// there but cannot be named, selected in a sentence, or messaged about.
    /// Same shape as the Qt client's "NoName - #42".
    static func fallbackDisplayName(userID: Int32) -> String {
        L10n.format("user.fallbackName", userID)
    }

    func isSubscriptionEnabled(_ option: UserSubscriptionOption) -> Bool {
        option.isEnabled(for: self)
    }
}

struct ConnectedServerChannel: Equatable, Identifiable {
    let id: Int32
    let parentID: Int32
    let name: String
    let topic: String
    let isPasswordProtected: Bool
    let isHidden: Bool
    let isCurrentChannel: Bool
    let pathComponents: [String]
    let children: [ConnectedServerChannel]
    let users: [ConnectedServerUser]
    /// Whether the local user may move people OUT of this channel: the
    /// account-wide move right, or operator status on this very channel.
    ///
    /// Carried in the snapshot rather than asked of the SDK on demand, because
    /// the answer is needed while building outline cells — one `queue.sync` per
    /// channel row, on the main thread, against the queue the message loop
    /// occupies and a reconnect attempt can hold for ~10 s. Computed here it
    /// costs one SDK call per channel on a thread that is already on the queue.
    /// (`ConnectedServerUser.isChannelOperator` can't answer this: it is
    /// computed against the user's OWN channel.)
    let canMoveUsersOut: Bool
    /// Who may send what in this channel (the "Transmit Control" menu).
    let transmitUsers: TransmitUsersList
    /// Whether the local user may edit `transmitUsers`: the account-wide
    /// `USERRIGHT_MODIFY_CHANNELS`, or operator status on this very channel —
    /// the server's rule in `UserUpdateChannel`. Snapshotted for the same reason
    /// as `canMoveUsersOut`: menu validation must not ask the SDK.
    let canControlTransmission: Bool

    var directUserCount: Int {
        users.count
    }

    var totalUserCount: Int {
        directUserCount + children.reduce(0) { $0 + $1.totalUserCount }
    }

    /// Human-readable path for pickers: the channel hierarchy without the root
    /// element, which carries the SERVER's display name rather than a channel
    /// name. A bare name can't distinguish same-named subchannels under
    /// different parents, which TeamTalk allows — "Music / General" can.
    /// Falls back to `name` for the root channel itself (empty path).
    var displayPath: String {
        let path = pathComponents.dropFirst()
        return path.isEmpty ? name : path.joined(separator: " / ")
    }
}

extension ConnectedServerSession {
    var currentUser: ConnectedServerUser? {
        findUser(in: rootChannels)
    }

    private func findUser(in channels: [ConnectedServerChannel]) -> ConnectedServerUser? {
        for ch in channels {
            if let u = ch.users.first(where: { $0.isCurrentUser }) { return u }
            if let u = findUser(in: ch.children) { return u }
        }
        return nil
    }

    var currentChannelName: String? {
        guard currentChannelID > 0 else { return nil }
        return findChannelByID(currentChannelID)?.name
    }

    func findChannelByID(_ id: Int32) -> ConnectedServerChannel? {
        findChannel(id: id, in: rootChannels)
    }

    func findUserByID(_ id: Int32) -> ConnectedServerUser? {
        findUser(id: id, in: rootChannels)
    }

    private func findUser(id: Int32, in channels: [ConnectedServerChannel]) -> ConnectedServerUser? {
        for ch in channels {
            if let user = ch.users.first(where: { $0.id == id }) { return user }
            if let user = findUser(id: id, in: ch.children) { return user }
        }
        return nil
    }

    private func findChannel(id: Int32, in channels: [ConnectedServerChannel]) -> ConnectedServerChannel? {
        for ch in channels {
            if ch.id == id { return ch }
            if let found = findChannel(id: id, in: ch.children) { return found }
        }
        return nil
    }
}

enum ServerTreeNode: Equatable {
    case channel(ConnectedServerChannel)
    case user(ConnectedServerUser)
}

// ServerTreeNode is the item type backing the channel NSOutlineView, so AppKit calls
// -hash on it constantly during reloads (heaviest right at connect, when the whole
// tree populates). Without Hashable, that hits a slow Obj-C reflection fallback —
// flagged by the runtime as a "severe performance problem" and a CPU drain in exactly
// the window the audio engine is starting. Hash by identity only (case + id), NOT the
// channel's recursive children/users (a synthesized hash would deep-traverse the whole
// subtree). This stays consistent with the synthesized Equatable: equal nodes share the
// same id, so they hash equally; differing-but-same-id nodes may collide, which Hashable
// permits. Equality (and thus outline item identity) is unchanged.
extension ServerTreeNode: Hashable {
    func hash(into hasher: inout Hasher) {
        switch self {
        case .channel(let channel):
            hasher.combine(0)
            hasher.combine(channel.id)
        case .user(let user):
            hasher.combine(1)
            hasher.combine(user.id)
        }
    }
}

struct FileTransferProgress: Equatable {
    let transferID: Int32
    let fileName: String
    let transferred: Int64
    let total: Int64
    let isDownload: Bool

    var percent: Int {
        guard total > 0 else { return 0 }
        return Int(min(transferred * 100 / total, 100))
    }
    var displayText: String { "\(percent) %" }
}

struct ChannelFile: Equatable, Identifiable {
    let id: Int32
    let channelID: Int32
    let name: String
    let size: Int64
    let uploader: String

    var formattedSize: String {
        let bytes = Double(size)
        if bytes < 1024 {
            return L10n.format("unit.bytes", size)
        } else if bytes < 1_048_576 {
            return L10n.format("unit.kilobytes", bytes / 1024)
        } else {
            return L10n.format("unit.megabytes", bytes / 1_048_576)
        }
    }
}

struct ConnectedServerSession: Equatable {
    let savedServer: SavedServerRecord
    let displayName: String
    let currentNickname: String
    let currentStatusMode: TeamTalkStatusMode
    let currentStatusMessage: String
    let currentGender: TeamTalkGender
    let statusText: String
    let currentChannelID: Int32
    let isAdministrator: Bool
    let rootChannels: [ConnectedServerChannel]
    /// Users connected to the server but not in any channel (nChannelID == 0).
    /// They have no node in the channel tree, so the Connected Users window
    /// surfaces them separately.
    let usersWithoutChannel: [ConnectedServerUser]
    let channelChatHistory: [ChannelChatMessage]
    let sessionHistory: [SessionHistoryEntry]
    let privateConversations: [PrivateConversation]
    let selectedPrivateConversationUserID: Int32?
    let channelFiles: [ChannelFile]
    let activeTransfers: [FileTransferProgress]
    let outputAudioReady: Bool
    let inputAudioReady: Bool
    let voiceTransmissionEnabled: Bool
    let canSendBroadcast: Bool
    /// Server-side rule (ServerNode::UserBan): banning needs USERRIGHT_BAN_USERS,
    /// NOT an admin account. Gating the ban actions on `isAdministrator` hid them
    /// from accounts the server would have accepted — reported by David, 2026-08-28.
    let canBanUsers: Bool
    /// Same rule, for kicking off the server (ServerNode::UserKick, chanid == 0):
    /// USERRIGHT_KICK_USERS, not an admin account.
    let canKickUsers: Bool
    let isNicknameLocked: Bool
    let isStatusLocked: Bool
    let audioStatusText: String
    let inputGainDB: Double
    let inputGainSetByChannel: Bool
    let outputGainDB: Double
    let recordingActive: Bool
    let mediaStreamingActive: Bool
    let mediaStreamingFileName: String?
    let mediaStreamingHasVideo: Bool
}

struct ConnectedUserAudioState: Equatable {
    let userID: Int32
    let isTalking: Bool
    let isMuted: Bool
    let isMediaFileMuted: Bool
    let isStreamingMediaFileVideo: Bool
}

struct ConnectedServerAudioRuntimeUpdate: Equatable {
    let userAudioStates: [Int32: ConnectedUserAudioState]
    let voiceTransmissionEnabled: Bool
    let audioStatusText: String
    let inputAudioReady: Bool
    let outputAudioReady: Bool
}

extension ConnectedServerUser {
    /// What `UserVolumeStore` remembers this user's volume and pan under (see `memoryName`).
    var volumeMemoryName: String {
        UserVolumeStore.memoryName(username: username, nickname: nickname)
    }
}
