import XCTest
@testable import GitHubReleaseUpdaterUI

final class UpdaterStringsTests: XCTestCase {
    func test_brazilian_portuguese_strings_populated_and_interpolated() {
        let s = UpdaterStrings.brazilianPortuguese
        let staticFields = [
            s.checkForUpdates,
            s.checking,
            s.installing,
            s.automaticallyCheck,
            s.updateButton,
            s.laterButton,
            s.dontRemindButton,
            s.upToDateTitle,
            s.checkFailedTitle,
            s.updateFailedTitle,
            s.updateFailedFooter,
            s.okButton,
            s.restartNeededTitle,
            s.updatedNotificationBody,
        ]
        for field in staticFields {
            XCTAssertFalse(field.isEmpty)
        }

        XCTAssertTrue(s.downloading(42).contains("42%"))
        XCTAssertTrue(s.updateTo("1.2.0").contains("1.2.0"))
        XCTAssertTrue(s.versionLine("1.0.0").contains("1.0.0"))

        let availableTitle = s.updateAvailableTitle("Demo", "1.2.0")
        XCTAssertTrue(availableTitle.contains("Demo"))
        XCTAssertTrue(availableTitle.contains("1.2.0"))

        let availableMessage = s.updateAvailableMessage("1.0.0", "12 MB")
        XCTAssertTrue(availableMessage.contains("1.0.0"))
        XCTAssertTrue(availableMessage.contains("12 MB"))

        XCTAssertTrue(s.upToDateMessage("1.2.0").contains("1.2.0"))
        XCTAssertTrue(s.restartNeededMessage("1.2.0").contains("1.2.0"))
        XCTAssertTrue(s.availableNotificationBody("1.2.0").contains(s.updateTo("1.2.0")))

        let updatedTitle = s.updatedNotificationTitle("Demo", "1.2.0")
        XCTAssertTrue(updatedTitle.contains("Demo"))
        XCTAssertTrue(updatedTitle.contains("1.2.0"))
    }

    func test_for_language_selects_expected_preset() {
        let cases: [(code: String, want: String)] = [
            ("pt-BR", UpdaterStrings.brazilianPortuguese.checkForUpdates),
            ("pt_BR", UpdaterStrings.brazilianPortuguese.checkForUpdates),
            ("pt-br", UpdaterStrings.brazilianPortuguese.checkForUpdates),
            ("pt", UpdaterStrings.brazilianPortuguese.checkForUpdates),
            ("pt-PT", UpdaterStrings.brazilianPortuguese.checkForUpdates),
            ("pt-Latn-BR", UpdaterStrings.brazilianPortuguese.checkForUpdates),
            ("zh", UpdaterStrings.simplifiedChinese.checkForUpdates),
            ("zh-Hans", UpdaterStrings.simplifiedChinese.checkForUpdates),
            ("zh-CN", UpdaterStrings.simplifiedChinese.checkForUpdates),
            ("zh_CN", UpdaterStrings.simplifiedChinese.checkForUpdates),
            ("zh-Hant", UpdaterStrings.simplifiedChinese.checkForUpdates),
            ("en", UpdaterStrings.english.checkForUpdates),
            ("en-US", UpdaterStrings.english.checkForUpdates),
            ("fr-FR", UpdaterStrings.english.checkForUpdates),
            ("pta", UpdaterStrings.english.checkForUpdates),
            ("", UpdaterStrings.english.checkForUpdates),
        ]
        for tc in cases {
            XCTAssertEqual(
                UpdaterStrings.forLanguage(tc.code).checkForUpdates,
                tc.want,
                "language=\(tc.code)"
            )
        }
    }
}
