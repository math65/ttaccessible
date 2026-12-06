//
//  ChannelSortModeTests.swift
//  ttaccessibleTests
//
//  The three orders of the channel tree. Creation order is the channel ID: the SDK
//  gives no creation date (issue #58).
//

import XCTest
@testable import ttaccessible

final class ChannelSortModeTests: XCTestCase {

    private func channel(
        _ id: Int32,
        _ name: String,
        children: [ConnectedServerChannel] = [],
        users: [ConnectedServerUser] = []
    ) -> ConnectedServerChannel {
        ConnectedServerChannel(
            id: id,
            parentID: 1,
            name: name,
            topic: "",
            isPasswordProtected: false,
            isHidden: false,
            isCurrentChannel: false,
            pathComponents: [name],
            children: children,
            users: users,
            canMoveUsersOut: false,
            transmitUsers: TransmitUsersList(isClassroom: false),
            canControlTransmission: false
        )
    }

    private func user(_ id: Int32) -> ConnectedServerUser {
        ConnectedServerUser(
            id: id,
            username: "user\(id)",
            nickname: "",
            channelID: 1,
            statusMode: .available,
            statusMessage: "",
            gender: .neutral,
            isCurrentUser: false,
            isAdministrator: false,
            isChannelOperator: false,
            isTalking: false,
            isMuted: false,
            isMediaFileMuted: false,
            isStreamingMediaFileVideo: false,
            isAway: false,
            isQuestion: false,
            ipAddress: "",
            clientName: "",
            clientVersion: "",
            volumeVoice: 0,
            volumeMediaFile: 0,
            subscriptionStates: [:],
            channelPathComponents: [],
            nameDisplayStyle: .nicknameAndUsername
        )
    }

    /// The balcony of issue #58, given out of order on purpose.
    private var balcony: [ConnectedServerChannel] {
        [
            channel(5, "A grand piano"),
            channel(2, "A comfortable wooden rocking chair"),
            channel(4, "A wrought iron railing"),
            channel(3, "a cushioned bench")
        ]
    }

    func testNameIsAlphabeticalWhateverTheCase() {
        XCTAssertEqual(AppPreferences.ChannelSortMode.name.sorted(balcony).map(\.id), [2, 3, 5, 4])
    }

    func testCreationOrderFollowsTheChannelIDs() {
        XCTAssertEqual(AppPreferences.ChannelSortMode.creationOrder.sorted(balcony).map(\.id), [2, 3, 4, 5])
    }

    func testSameNamesFallBackToTheID() {
        let twins = [channel(9, "Music"), channel(8, "music")]
        XCTAssertEqual(AppPreferences.ChannelSortMode.name.sorted(twins).map(\.id), [8, 9])
    }

    func testUserCountCountsSubchannelsThenFallsBackToTheName() {
        let channels = [
            channel(2, "Zebra"),
            channel(3, "Apple"),
            channel(4, "Deep", children: [channel(5, "Inner", users: [user(1), user(2)])]),
            channel(6, "Direct", users: [user(3)])
        ]
        XCTAssertEqual(AppPreferences.ChannelSortMode.userCount.sorted(channels).map(\.id), [4, 6, 3, 2])
    }

    func testStoredValuesAreUnchanged() {
        XCTAssertEqual(AppPreferences.ChannelSortMode.allCases.map(\.rawValue), ["name", "userCount", "creationOrder"])
    }
}
