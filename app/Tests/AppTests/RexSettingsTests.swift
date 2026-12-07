import Core
import XCTest
@testable import App

final class RexSettingsTests: XCTestCase {
    func testAutoDetectionSelectsRexOnlyAfterEveryExistingTerminal() {
        let priorities = [
            (true, false, false, false, false, Terminal.iterm),
            (false, true, false, false, false, Terminal.wezterm),
            (false, false, true, false, false, Terminal.warp),
            (false, false, false, true, false, Terminal.cmux),
            (false, false, false, false, true, Terminal.cmuxNightly),
            (false, false, false, false, false, Terminal.rex),
        ]
        for (iterm, wezterm, warp, cmux, nightly, expected) in priorities {
            XCTAssertEqual(Settings.terminalForInstalledTerminals(
                iterm: iterm, wezterm: wezterm, warp: warp, cmux: cmux, cmuxNightly: nightly, rex: true
            ), expected)
        }
    }

    func testRexTerminalErrorsUseAllFiveCatalogsAndKeepDetails() {
        let oldResources = AppLocalization.resourcesPath
        let oldTag = AppLocalization.tagOverrideForTesting
        defer {
            AppLocalization.resourcesPath = oldResources
            AppLocalization.tagOverrideForTesting = oldTag
        }
        AppLocalization.resourcesPath = SetupWindowLayoutTests.sourceResources

        for tag in supportedLocales {
            AppLocalization.tagOverrideForTesting = tag
            let cases: [(TerminalError, String)] = [
                (.rexNotFound, localized("app.error.rex.notFound")),
                (.rexRemoteControlOff, localized(
                    "app.setup.problem.rex.remoteControlOff.cause",
                    localized("app.setup.general.afterAction.terminal"),
                    localized("app.setup.general.afterAction.current")
                )),
                (.rexNotReachable("client.list"), localized("app.error.rex.notReachable", "client.list")),
                (.rexRPCFailed("write"), localized("app.error.rex.rpcFailed", "write")),
            ]
            for (error, expected) in cases {
                XCTAssertFalse(expected.hasPrefix("app."), tag)
                XCTAssertEqual(localizedErrorMessage(error), expected, tag)
            }
            XCTAssertTrue(localizedErrorMessage(.rexNotReachable("client.list") as TerminalError).contains("client.list"))
            XCTAssertTrue(localizedErrorMessage(.rexRPCFailed("write") as TerminalError).contains("write"))
        }
    }
}
