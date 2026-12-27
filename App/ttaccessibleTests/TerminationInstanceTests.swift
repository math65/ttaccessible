//
//  TerminationInstanceTests.swift
//  ttaccessibleTests
//
//  Disconnecting keeps the SDK instance warm for the next connect. Quitting has to close it:
//  left open, the SDK's static destructors deleted it inside exit() without waiting for its
//  reactor thread, and the app could crash on the way out.
//

import XCTest
@testable import ttaccessible

final class TerminationInstanceTests: XCTestCase {

    private let suite = "com.math65.ttaccessible.tests.TerminationInstanceTests"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func makeController() -> TeamTalkConnectionController {
        TeamTalkConnectionController(
            preferencesStore: AppPreferencesStore(),
            passwordStore: ServerPasswordStore(
                serviceName: suite,
                defaults: UserDefaults(suiteName: suite)!
            )
        )
    }

    func testDisconnectKeepsTheInstanceWarmAndQuittingClosesIt() throws {
        let controller = makeController()
        controller.instance = try controller.createInstanceLocked()

        controller.disconnectSynchronously()
        XCTAssertNil(controller.instance)
        XCTAssertNotNil(controller.reusableInstance, "a disconnect must keep the instance for a fast reconnect")

        controller.shutDownForTermination()
        XCTAssertNil(controller.instance)
        XCTAssertNil(controller.reusableInstance)
    }

    func testQuittingClosesAPrewarmedInstanceNobodyUsed() throws {
        let controller = makeController()
        controller.prewarmBoxedInstance = try controller.createInstanceLocked()

        controller.shutDownForTermination()
        XCTAssertNil(controller.prewarmBoxedInstance)
    }
}
