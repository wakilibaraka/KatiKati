import Foundation
import XCTest
@testable import KatiKati

final class AutomationCommandTests: XCTestCase {
    private func request(_ string: String) -> Result<AutomationRequest, AutomationCommandError> {
        AutomationCommand.request(for: URL(string: string)!)
    }

    /// The parse result is a command-or-message pair without `Equatable`; compare the command half.
    private func parsed(_ request: String) -> WorkspaceControlCommand? {
        guard case .command(let command) = WorkspaceControlServer.parse(request) else { return nil }
        return command
    }

    func testRunAcceptsSwiftAndShellSpellings() {
        XCTAssertEqual(request("katikati://run/snapLeftHalf"), .success(.run(.snapLeftHalf)))
        XCTAssertEqual(request("katikati://run/snap-left-half"), .success(.run(.snapLeftHalf)))
        XCTAssertEqual(request("katikati://run/SNAP_LEFT_HALF"), .success(.run(.snapLeftHalf)))
        XCTAssertEqual(request("katikati://run/window-grow-top"), .success(.run(.windowGrowTop)))
        XCTAssertEqual(request("katikati://run/snapUndo"), .success(.run(.snapUndo)))
        XCTAssertEqual(request("katikati://run/windowStash"), .success(.run(.windowStash)))
    }

    func testRunAcceptsQuerySpelling() {
        XCTAssertEqual(request("katikati://run?action=snapRightHalf"), .success(.run(.snapRightHalf)))
    }

    func testMissingAndUnknownActionsAreDistinctErrors() {
        XCTAssertEqual(request("katikati://run"), .failure(.missingAction))
        XCTAssertEqual(request("katikati://run/nope"), .failure(.unknownAction("nope")))
    }

    func testListRoutesBothKinds() {
        XCTAssertEqual(request("katikati://list/windows"), .success(.listWindows))
        XCTAssertEqual(request("katikati://list/screens"), .success(.listScreens))
        XCTAssertEqual(request("katikati://list/printers"), .failure(.unknownCommand("printers")))
    }

    func testForeignSchemeAndUnknownHostAreRejected() {
        XCTAssertEqual(request("https://run/snapLeftHalf"), .failure(.unsupportedScheme))
        XCTAssertEqual(request("katikati://frobnicate"), .failure(.unknownCommand("frobnicate")))
    }

    func testEveryShortcutRawValueRoundTripsThroughTheNameLookup() {
        for action in ShortcutAction.allCases {
            XCTAssertEqual(AutomationCommand.action(named: action.rawValue), action)
            let dashed = action.rawValue
                .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1-$2", options: .regularExpression)
                .lowercased()
            XCTAssertEqual(AutomationCommand.action(named: dashed), action)
        }
        XCTAssertEqual(AutomationCommand.actionNames.count, ShortcutAction.allCases.count)
    }

    func testControlSocketParsesRunAndList() {
        XCTAssertEqual(parsed("run snap-left-half"), .run(.snapLeftHalf))
        XCTAssertEqual(parsed("RUN snapUndo"), .run(.snapUndo))
        XCTAssertEqual(parsed("list windows"), .listWindows)
        XCTAssertEqual(parsed("list screens"), .listScreens)
    }

    func testControlSocketRejectsIncompleteOrUnknownRunAndList() {
        guard case .error(let missingRun) = WorkspaceControlServer.parse("run") else {
            return XCTFail("run without an action should fail")
        }
        XCTAssertTrue(missingRun.contains("action"))
        guard case .error(let unknownRun) = WorkspaceControlServer.parse("run nope") else {
            return XCTFail("an unknown action should fail")
        }
        XCTAssertTrue(unknownRun.contains("nope"))
        guard case .error = WorkspaceControlServer.parse("list") else {
            return XCTFail("list without a kind should fail")
        }
        guard case .error = WorkspaceControlServer.parse("list printers") else {
            return XCTFail("an unknown list kind should fail")
        }
    }

    func testControlSocketStillParsesTheOlderCommands() {
        XCTAssertEqual(parsed("status"), .status)
        XCTAssertEqual(parsed("snap"), .showSnapPicker)
        guard case .error = WorkspaceControlServer.parse("") else {
            return XCTFail("an empty request should fail")
        }
    }
}