//
//  ServerErrorText.swift
//  ttaccessible
//

import Foundation

/// The localized text of the SDK's error codes (`ClientError`).
///
/// The server sends its own description with each refusal, but in hard-coded English
/// (`GetErrorDescription` in the SDK). The code is what can be translated, so the app
/// goes by it and keeps the server's text only for a code it doesn't know.
nonisolated enum ServerErrorText {
    /// Keys shared with the places that already had their own text for the code.
    private static let keys: [Int: String] = [
        Int(CMDERR_SYNTAX_ERROR.rawValue): "server.error.syntax",
        Int(CMDERR_UNKNOWN_COMMAND.rawValue): "server.error.unknownCommand",
        Int(CMDERR_MISSING_PARAMETER.rawValue): "server.error.missingParameter",
        Int(CMDERR_INCOMPATIBLE_PROTOCOLS.rawValue): "server.error.incompatibleProtocols",
        Int(CMDERR_UNKNOWN_AUDIOCODEC.rawValue): "server.error.unknownAudioCodec",
        Int(CMDERR_INVALID_USERNAME.rawValue): "server.error.invalidUsername",
        Int(CMDERR_INCORRECT_CHANNEL_PASSWORD.rawValue): "connectedServer.channelPassword.error.incorrect",
        Int(CMDERR_INVALID_ACCOUNT.rawValue): "server.error.invalidAccount",
        Int(CMDERR_MAX_SERVER_USERS_EXCEEDED.rawValue): "server.error.serverFull",
        Int(CMDERR_MAX_CHANNEL_USERS_EXCEEDED.rawValue): "server.error.channelFull",
        Int(CMDERR_SERVER_BANNED.rawValue): "server.error.serverBanned",
        Int(CMDERR_NOT_AUTHORIZED.rawValue): "server.error.notAuthorized",
        Int(CMDERR_MAX_DISKUSAGE_EXCEEDED.rawValue): "files.error.uploadQuotaExceeded",
        Int(CMDERR_INCORRECT_OP_PASSWORD.rawValue): "server.error.incorrectOperatorPassword",
        Int(CMDERR_AUDIOCODEC_BITRATE_LIMIT_EXCEEDED.rawValue): "server.error.bitrateLimit",
        Int(CMDERR_MAX_LOGINS_PER_IPADDRESS_EXCEEDED.rawValue): "server.error.maxLoginsPerAddress",
        Int(CMDERR_MAX_CHANNELS_EXCEEDED.rawValue): "server.error.maxChannels",
        Int(CMDERR_COMMAND_FLOOD.rawValue): "server.error.commandFlood",
        Int(CMDERR_CHANNEL_BANNED.rawValue): "server.error.channelBanned",
        Int(CMDERR_MAX_FILETRANSFERS_EXCEEDED.rawValue): "server.error.maxFileTransfers",
        Int(CMDERR_NOT_LOGGEDIN.rawValue): "server.error.notLoggedIn",
        Int(CMDERR_ALREADY_LOGGEDIN.rawValue): "server.error.alreadyLoggedIn",
        Int(CMDERR_NOT_IN_CHANNEL.rawValue): "server.error.notInChannel",
        Int(CMDERR_ALREADY_IN_CHANNEL.rawValue): "server.error.alreadyInChannel",
        Int(CMDERR_CHANNEL_ALREADY_EXISTS.rawValue): "server.error.channelAlreadyExists",
        Int(CMDERR_CHANNEL_NOT_FOUND.rawValue): "server.error.channelNotFound",
        Int(CMDERR_USER_NOT_FOUND.rawValue): "server.error.userNotFound",
        Int(CMDERR_BAN_NOT_FOUND.rawValue): "server.error.banNotFound",
        Int(CMDERR_FILETRANSFER_NOT_FOUND.rawValue): "server.error.fileTransferNotFound",
        Int(CMDERR_OPENFILE_FAILED.rawValue): "server.error.openFileFailed",
        Int(CMDERR_ACCOUNT_NOT_FOUND.rawValue): "server.error.accountNotFound",
        Int(CMDERR_FILE_NOT_FOUND.rawValue): "server.error.fileNotFound",
        Int(CMDERR_FILE_ALREADY_EXISTS.rawValue): "server.error.fileAlreadyExists",
        Int(CMDERR_FILESHARING_DISABLED.rawValue): "server.error.fileSharingDisabled",
        Int(CMDERR_CHANNEL_HAS_USERS.rawValue): "server.error.channelHasUsers",
        Int(CMDERR_LOGINSERVICE_UNAVAILABLE.rawValue): "teamtalk.connection.error.webLoginServiceUnavailable",
        Int(CMDERR_CHANNEL_CANNOT_BE_HIDDEN.rawValue): "server.error.channelCannotBeHidden",
        Int(INTERR_SNDINPUT_FAILURE.rawValue): "server.error.soundInputFailure",
        Int(INTERR_SNDOUTPUT_FAILURE.rawValue): "server.error.soundOutputFailure",
        Int(INTERR_AUDIOCODEC_INIT_FAILED.rawValue): "server.error.audioCodecInitFailed",
        Int(INTERR_AUDIOPREPROCESSOR_INIT_FAILED.rawValue): "server.error.audioPreprocessorInitFailed",
        Int(INTERR_TTMESSAGE_QUEUE_OVERFLOW.rawValue): "server.error.messageQueueOverflow",
        Int(INTERR_SNDEFFECT_FAILURE.rawValue): "server.error.soundEffectFailure"
    ]

    static var allKeys: [String] { Array(keys.values) }

    static func localizationKey(forErrorNumber number: Int) -> String? {
        keys[number]
    }

    static func text(forErrorNumber number: Int) -> String? {
        keys[number].map { L10n.text($0) }
    }
}
