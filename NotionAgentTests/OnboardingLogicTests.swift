import XCTest
@testable import NotionAgent

final class OnboardingLogicTests: XCTestCase {

    // MARK: - Account step

    func testVendoModeNeedsConnectedVendo() {
        XCTAssertTrue(OnboardingLogic.accountReady(
            mode: .vendo, vendoState: .connected(workspace: "Acme"), hasAnthropicKey: false
        ))
        XCTAssertTrue(OnboardingLogic.accountReady(
            mode: .vendo, vendoState: .connected(workspace: nil), hasAnthropicKey: false
        ))
        XCTAssertTrue(OnboardingLogic.accountReady(
            mode: .vendo, vendoState: .awaitingNotion, hasAnthropicKey: false
        ))
    }

    func testVendoModeNotReadyWhileValidatingOrErrored() {
        XCTAssertFalse(OnboardingLogic.accountReady(
            mode: .vendo, vendoState: .notConnected, hasAnthropicKey: true
        ))
        XCTAssertFalse(OnboardingLogic.accountReady(
            mode: .vendo, vendoState: .validating, hasAnthropicKey: true
        ))
        XCTAssertFalse(OnboardingLogic.accountReady(
            mode: .vendo, vendoState: .error("nope"), hasAnthropicKey: true
        ))
    }

    func testManualModeNeedsAnthropicKey() {
        XCTAssertTrue(OnboardingLogic.accountReady(
            mode: .manual, vendoState: .notConnected, hasAnthropicKey: true
        ))
        XCTAssertFalse(OnboardingLogic.accountReady(
            mode: .manual, vendoState: .connected(workspace: "Acme"), hasAnthropicKey: false
        ))
    }

    // MARK: - Test write gating

    func testTestWriteNeedsEverything() {
        XCTAssertTrue(OnboardingLogic.canRunTestWrite(accountReady: true, notionConnected: true, defaultPageSet: true))
        XCTAssertFalse(OnboardingLogic.canRunTestWrite(accountReady: false, notionConnected: true, defaultPageSet: true))
        XCTAssertFalse(OnboardingLogic.canRunTestWrite(accountReady: true, notionConnected: false, defaultPageSet: true))
        XCTAssertFalse(OnboardingLogic.canRunTestWrite(accountReady: true, notionConnected: true, defaultPageSet: false))
    }

    // MARK: - Progress counting

    func testProgressIgnoresUnverifiableSteps() {
        let result = OnboardingLogic.progress([true, false, true, nil])
        XCTAssertEqual(result.done, 2)
        XCTAssertEqual(result.total, 3)
    }

    func testProgressAllDone() {
        let result = OnboardingLogic.progress([true, true, nil])
        XCTAssertEqual(result.done, 2)
        XCTAssertEqual(result.total, 2)
    }

    // MARK: - First launch flag

    func testConsumeFirstLaunchIsTrueExactlyOnce() {
        let suite = "OnboardingLogicTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(AppDelegate.consumeFirstLaunch(defaults: defaults))
        XCTAssertFalse(AppDelegate.consumeFirstLaunch(defaults: defaults))
        XCTAssertFalse(AppDelegate.consumeFirstLaunch(defaults: defaults))
    }

    // MARK: - Model picker safety

    func testModelOptionsKnownTagDoesNotDuplicate() {
        let options = SettingsView.modelOptions(including: "claude-sonnet-4-6")
        XCTAssertEqual(options.count, 3)
        XCTAssertEqual(options.filter { $0.tag == "claude-sonnet-4-6" }.count, 1)
    }

    func testModelOptionsUnknownTagGetsCustomEntry() {
        let options = SettingsView.modelOptions(including: "claude-3-5-sonnet-legacy")
        XCTAssertEqual(options.count, 4)
        let custom = options.last
        XCTAssertEqual(custom?.tag, "claude-3-5-sonnet-legacy")
        XCTAssertTrue(custom?.label.contains("Custom") == true)
    }

    func testModelOptionsEmptyTagAddsNothing() {
        XCTAssertEqual(SettingsView.modelOptions(including: "").count, 3)
    }
}
