//
//  SavedServerRecord.swift
//  ttaccessible
//
//  Created by Mathieu Martin on 17/03/2026.
//

import Foundation

struct SavedServerRecord: Codable, Identifiable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case host
        case tcpPort
        case udpPort
        case encrypted
        case nickname
        case username
        case useWebLogin
        case initialChannelPath
        case initialChannelPassword
        case encryption
    }

    let id: UUID
    var name: String
    var host: String
    var tcpPort: Int
    var udpPort: Int
    var encrypted: Bool
    var nickname: String
    var username: String
    /// When true, this server logs in via a bearware.dk web login (the username
    /// is the `"bearware"` sentinel and the password is resolved at connect time
    /// from the stored BearWare credential). Stored explicitly rather than
    /// inferred from the username so a genuine local account named "bearware"
    /// is not misclassified.
    var useWebLogin: Bool

    var initialChannelPath: String
    var initialChannelPassword: String

    /// TLS peer-verification settings. Only meaningful when `encrypted` is true.
    /// Absent from records written by builds before 1.13, hence the defaulted
    /// decode below.
    var encryption: ServerEncryptionSettings

    init(
        id: UUID,
        name: String,
        host: String,
        tcpPort: Int,
        udpPort: Int,
        encrypted: Bool,
        nickname: String,
        username: String,
        useWebLogin: Bool = false,
        initialChannelPath: String = "",
        initialChannelPassword: String = "",
        encryption: ServerEncryptionSettings = ServerEncryptionSettings()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.tcpPort = tcpPort
        self.udpPort = udpPort
        self.encrypted = encrypted
        self.nickname = nickname
        self.username = username
        self.useWebLogin = useWebLogin
        self.initialChannelPath = initialChannelPath
        self.initialChannelPassword = initialChannelPassword
        self.encryption = encryption
    }

    /// Query values may hold `&`, `=`, `+` or `#` (passwords): `.urlQueryAllowed` leaves those raw and breaks the link.
    private static let queryValueAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))

    func generateLink(password: String? = nil, channelPath: String? = nil, channelPassword: String? = nil) -> String {
        func encoded(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed) ?? value
        }
        var url = "tt://\(host)?tcpport=\(tcpPort)&udpport=\(udpPort)&encrypted=\(encrypted)"
        if !username.isEmpty {
            url += "&username=\(encoded(username))"
        }
        if let pass = password, !pass.isEmpty {
            url += "&password=\(encoded(pass))"
        }
        if let channel = channelPath, !channel.isEmpty {
            url += "&channel=\(encoded(channel))"
        }
        if let chanPass = channelPassword, !chanPass.isEmpty {
            url += "&chanpasswd=\(encoded(chanPass))"
        }
        return url
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        tcpPort = try container.decode(Int.self, forKey: .tcpPort)
        udpPort = try container.decode(Int.self, forKey: .udpPort)
        encrypted = try container.decode(Bool.self, forKey: .encrypted)
        nickname = try container.decode(String.self, forKey: .nickname)
        username = try container.decode(String.self, forKey: .username)
        useWebLogin = try container.decodeIfPresent(Bool.self, forKey: .useWebLogin) ?? false
        initialChannelPath = try container.decodeIfPresent(String.self, forKey: .initialChannelPath) ?? ""
        initialChannelPassword = try container.decodeIfPresent(String.self, forKey: .initialChannelPassword) ?? ""
        encryption = try container.decodeIfPresent(ServerEncryptionSettings.self, forKey: .encryption) ?? ServerEncryptionSettings()
    }
}
