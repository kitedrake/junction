import XCTest
@testable import JunctionCore

final class QuitPromptTests: XCTestCase {
    func testAsksWhileRoutingAndOffersToCloseTheWindowFirst() throws {
        let prompt = try XCTUnwrap(QuitPrompt.make(.init(runningSinks: 3, windowOpen: true)))
        XCTAssertEqual(prompt.choices, [.closeWindow, .quit, .cancel])
        XCTAssertEqual(prompt.choices.map(QuitPrompt.title), ["Close Window", "Quit", "Cancel"])
        XCTAssertTrue(prompt.detail.contains("Sound stops on your virtual devices and outputs"))
        XCTAssertTrue(prompt.detail.contains("close the window instead"))
    }

    func testWithoutAWindowOnlyQuitOrCancel() throws {
        let prompt = try XCTUnwrap(QuitPrompt.make(.init(runningSinks: 1, windowOpen: false)))
        XCTAssertEqual(prompt.choices, [.quit, .cancel])
        XCTAssertFalse(prompt.detail.contains("close the window"))
        XCTAssertTrue(prompt.detail.contains("menu bar"))
    }

    func testQuitsWithoutAskingWhenQuittingSilencesNothingOrIsntTheUsers() {
        // Nothing playing.
        XCTAssertNil(QuitPrompt.make(.init(runningSinks: 0, windowOpen: true)))
        // Turned off in Settings or with "Don't ask again".
        XCTAssertNil(QuitPrompt.make(.init(asks: false, runningSinks: 2, windowOpen: true)))
        // Junction Helper keeps routing after Junction quits.
        XCTAssertNil(QuitPrompt.make(.init(runningSinks: 2, routingOutlivesJunction: true, windowOpen: true)))
        // Logging out, restarting or shutting down must never wait on a question.
        XCTAssertNil(QuitPrompt.make(.init(runningSinks: 2, quitByMacOS: true, windowOpen: true)))
        // An update relaunching Junction, uninstalling, snapshot mode.
        XCTAssertNil(QuitPrompt.make(.init(runningSinks: 2, quitByJunction: true, windowOpen: false)))
    }
}
