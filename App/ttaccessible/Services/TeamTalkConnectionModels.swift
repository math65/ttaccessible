//
//  TeamTalkConnectionModels.swift
//  ttaccessible
//
//  Extracted from TeamTalkConnectionController.swift
//

import Foundation

// MARK: - Incoming text message

enum IncomingTextMessageKind {
    case privateMessage
    case channelMessage
    case broadcastMessage
}

struct IncomingTextMessageEvent {
    let id: UUID
    let kind: IncomingTextMessageKind
    let senderName: String
    let content: String
}

// MARK: - Server properties model

struct ServerPropertiesData {
    var name: String
    var motdRaw: String
    var maxUsers: Int32
    var userTimeout: Int32
    var loginDelayMSec: Int32
    var maxLoginAttempts: Int32
    var maxLoginsPerIPAddress: Int32
    var autoSave: Bool
    var maxVoiceTxPerSecond: Int32
    var maxVideoCaptureTxPerSecond: Int32
    var maxMediaFileTxPerSecond: Int32
    var maxDesktopTxPerSecond: Int32
    var maxTotalTxPerSecond: Int32
    var tcpPort: Int32
    var udpPort: Int32
    /// Read-only, reported by the server.
    var serverVersion: String
    /// Read-only, reported by the server.
    var serverProtocolVersion: String
}

// MARK: - Banned user model

struct BannedUserProperties {
    var ipAddress: String
    var channelPath: String
    var banTime: String
    var nickname: String
    var username: String
    var banTypes: UInt32
    var owner: String

    var displayBanType: String {
        var parts: [String] = []
        if (banTypes & UInt32(BANTYPE_IPADDR.rawValue)) != 0   { parts.append(L10n.text("bans.type.ip")) }
        if (banTypes & UInt32(BANTYPE_USERNAME.rawValue)) != 0 { parts.append(L10n.text("bans.type.username")) }
        if (banTypes & UInt32(BANTYPE_CHANNEL.rawValue)) != 0  { parts.append(L10n.text("bans.type.channel")) }
        return parts.joined(separator: ", ")
    }

    var displayName: String {
        nickname.isEmpty ? username : nickname
    }
}

// MARK: - User account model

enum UserAccountType {
    case defaultUser
    case admin
    case disabled
}

struct UserAccountProperties {
    var username: String
    /// Current nickname of the user logged in with this account, empty when
    /// offline (accounts themselves carry no nickname in the protocol).
    var onlineNickname: String = ""
    var password: String
    var userType: UserAccountType
    var userRights: UInt32
    var initChannel: String
    var note: String
    var audioBpsLimit: Int32
    var commandsLimit: Int32
    var commandsIntervalMSec: Int32
    var lastLoginTime: String

    static let defaultUserRights: UInt32 = {
        let bits: [UInt32] = [
            UInt32(USERRIGHT_MULTI_LOGIN.rawValue),
            UInt32(USERRIGHT_VIEW_ALL_USERS.rawValue),
            UInt32(USERRIGHT_CREATE_TEMPORARY_CHANNEL.rawValue),
            UInt32(USERRIGHT_UPLOAD_FILES.rawValue),
            UInt32(USERRIGHT_DOWNLOAD_FILES.rawValue),
            UInt32(USERRIGHT_TRANSMIT_VOICE.rawValue),
            UInt32(USERRIGHT_TEXTMESSAGE_USER.rawValue),
            UInt32(USERRIGHT_TEXTMESSAGE_CHANNEL.rawValue)
        ]
        return bits.reduce(0, |)
    }()

    init() {
        username = ""
        password = ""
        userType = .defaultUser
        userRights = UserAccountProperties.defaultUserRights
        initChannel = ""
        note = ""
        audioBpsLimit = 0
        commandsLimit = 0
        commandsIntervalMSec = 0
        lastLoginTime = ""
    }
}

// MARK: - Private messages presentation

enum PrivateMessagesPresentationReason {
    case userInitiated
    case incomingMessage
}

// MARK: - Connection error

enum TeamTalkConnectionError: LocalizedError {
    case sdkUnavailable
    case connectionStartFailed
    case loginStartFailed
    case connectionFailed
    /// The connection dropped mid-command AND an automatic reconnect was armed.
    /// Unwinds the command without an error dialog: the UI is already showing
    /// the reconnecting state, and stacking an alert on top of it is confusing
    /// — most of all under VoiceOver.
    case connectionLostReconnecting
    case connectionTimeout
    case loginFailed(String)
    case incorrectChannelPassword(String)
    case internalError(String)
    case webLoginNotConfigured
    case webLoginFailed(String)
    /// TLS handshake refused — most often the server certificate failing to
    /// chain up to the CA pinned on the record. Carries OpenSSL's own text.
    case encryptionFailed(String)

    var errorDescription: String? {
        switch self {
        case .sdkUnavailable:
            return L10n.text("teamtalk.connection.error.sdkUnavailable")
        case .connectionStartFailed:
            return L10n.text("teamtalk.connection.error.connectionStartFailed")
        case .loginStartFailed:
            return L10n.text("teamtalk.connection.error.loginStartFailed")
        case .connectionFailed, .connectionLostReconnecting:
            return L10n.text("teamtalk.connection.error.connectionFailed")
        case .connectionTimeout:
            return L10n.text("teamtalk.connection.error.timeout")
        case .webLoginNotConfigured:
            return L10n.text("teamtalk.connection.error.webLoginNotConfigured")
        case .loginFailed(let message), .incorrectChannelPassword(let message), .internalError(let message), .webLoginFailed(let message), .encryptionFailed(let message):
            return message
        }
    }

    /// Whether `error` is a drop that already armed an automatic reconnect, and
    /// so must not raise a dialog. Takes an `Error` because that is what the
    /// presentation layer holds: every command completes with `Result<_, Error>`,
    /// and this case is indistinguishable from `.connectionFailed` by its
    /// message alone — both read "the connection to the server failed".
    static func isReconnectingDrop(_ error: Error) -> Bool {
        guard let error = error as? TeamTalkConnectionError else { return false }
        if case .connectionLostReconnecting = error { return true }
        return false
    }
}

// MARK: - Connect options

struct TeamTalkConnectOptions {
    var nicknameOverride: String?
    var statusMessage: String?
    var genderOverride: TeamTalkGender?
    var initialChannelPath: String?
    var initialChannelPassword: String
    var preferJoinLastChannelFromServer: Bool
    /// TLS client private key for a connection whose record was never saved —
    /// a `.tt` file opened straight from the Finder. Saved servers keep theirs
    /// in the keychain instead, keyed by record ID.
    var clientPrivateKeyOverride: String?

    init(
        nicknameOverride: String? = nil,
        statusMessage: String? = nil,
        genderOverride: TeamTalkGender? = nil,
        initialChannelPath: String? = nil,
        initialChannelPassword: String = "",
        preferJoinLastChannelFromServer: Bool = false,
        clientPrivateKeyOverride: String? = nil
    ) {
        self.nicknameOverride = nicknameOverride
        self.statusMessage = statusMessage
        self.genderOverride = genderOverride
        self.initialChannelPath = initialChannelPath
        self.initialChannelPassword = initialChannelPassword
        self.preferJoinLastChannelFromServer = preferJoinLastChannelFromServer
        self.clientPrivateKeyOverride = clientPrivateKeyOverride
    }
}

/// A channel join deferred until the login command has finished, so that the
/// whole channel tree is known when its paths are resolved.
struct PendingLoginJoin {
    let instance: UnsafeMutableRawPointer
    let commandID: INT32
    let deadline: Date
    let join: () -> Void
}

// MARK: - Channel properties (extracted from TeamTalkConnectionController nested types)

struct OpusCodecSettings {
    var channels: Int32       // 1 = mono, 2 = stereo
    var sampleRate: Int32     // 8000, 12000, 16000, 24000, 48000
    var bitrate: Int32        // in bps (UI displays kbps)
    var application: Int32    // OPUS_APPLICATION_VOIP (2048) or OPUS_APPLICATION_AUDIO (2049)

    static let supportedSampleRates: [Int32] = [8000, 12000, 16000, 24000, 48000]
    static let defaultSettings = OpusCodecSettings(channels: 1, sampleRate: 48000, bitrate: 64000, application: 2048)
}

struct ChannelProperties {
    var name: String
    var topic: String
    var password: String
    var maxUsers: Int32
    var isPermanent: Bool
    var isSoloTransmit: Bool
    var isNoVoiceActivation: Bool
    var isNoRecording: Bool
    /// Only users an operator has listed may transmit here (`CHANNEL_CLASSROOM`).
    var isClassroom: Bool
    /// Ordinary users hear operators and admins only (`CHANNEL_OPERATOR_RECVONLY`).
    var isOperatorRecvOnly: Bool
    /// Invisible to anyone without `USERRIGHT_VIEW_HIDDEN_CHANNELS`.
    var isHidden: Bool
    /// Grants channel-operator status to whoever joins with it.
    var operatorPassword: String
    /// Milliseconds the server waits before handing the floor to the next person
    /// in a solo-transmit channel's queue. Meaningless in any other channel.
    var transmitQueueDelayMSec: Int32
    /// Longest a single voice or media stream may run before the server cuts it,
    /// in milliseconds. Zero means no limit.
    var voiceTimeOutMSec: Int32
    var mediaFileTimeOutMSec: Int32
    var opusCodec: OpusCodecSettings?
    /// Channel file-storage quota in bytes (SDK `nDiskQuota`); shown as KB in
    /// the dialog, matching the official client.
    var diskQuotaBytes: Int64
}

struct ChannelInfo {
    let id: Int32
    let parentID: Int32
    let name: String
    let topic: String
    let password: String
    let maxUsers: Int32
    let isPermanent: Bool
    let isSoloTransmit: Bool
    let isNoVoiceActivation: Bool
    let isNoRecording: Bool
    let isClassroom: Bool
    let isOperatorRecvOnly: Bool
    let isHidden: Bool
    let operatorPassword: String
    let transmitQueueDelayMSec: Int32
    let voiceTimeOutMSec: Int32
    let mediaFileTimeOutMSec: Int32
    let opusCodec: OpusCodecSettings?
    let diskQuotaBytes: Int64
}
