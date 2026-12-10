import XCTest
@testable import SlashCommandCore

final class PressGateTests: XCTestCase {
    func testIdleRuns() {
        XCTAssertEqual(PressGate.decide(busy: false, awaitingConfirmation: false), .run)
        XCTAssertEqual(PressGate.decide(busy: false, awaitingConfirmation: true), .run)
    }

    func testBusyDropsWithNotice() {
        XCTAssertEqual(PressGate.decide(busy: true, awaitingConfirmation: false), .dropWithNotice)
    }

    func testBusyWhileAwaitingConfirmationDropsSilently() {
        XCTAssertEqual(PressGate.decide(busy: true, awaitingConfirmation: true), .dropSilently)
    }
}
