import Foundation
import Testing
@testable import Jovra

/// W1-02: the iPhone v1 app declares only what v1 ships. No HealthKit (it returns with T59), nothing of JOVRA Studio or
/// JOVRA Room (their packages keep their own CI), and a microphone string that names no feature v1 does not ship.
/// These checks read the built app, so they hold for whichever configuration the suite runs in (CI runs it in Debug and
/// in Release).
@Suite("Release target hygiene")
struct ReleaseTargetHygieneTests {
    static let microphoneUsage = "Optional. With the microphone on, JOVRA records sound with your video. Recording works without it, and the video is saved without sound."

    /// Keys v1 must not declare: HealthKit's usage string, JOVRA Room's local-network use and its Bonjour service type,
    /// and the Studio environment.
    static let undeclaredKeys = [
        "NSHealthUpdateUsageDescription", "NSHealthShareUsageDescription",
        "NSLocalNetworkUsageDescription", "NSBonjourServices", "JovraStudioEnvironment",
    ]

    @Test("Info.plist declares no HealthKit, Room or Studio key, in the base or the localized dictionary")
    func noUnshippedKeys() throws {
        let info = try #require(Bundle.main.infoDictionary)
        let localized = Bundle.main.localizedInfoDictionary ?? [:]
        for key in Self.undeclaredKeys {
            #expect(info[key] == nil, "\(key) is in Info.plist")
            #expect(localized[key] == nil, "\(key) is in InfoPlist.strings")
        }
    }

    @Test("the only background task identifiers are overnight processing and continued processing")
    func backgroundTaskIdentifiers() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["BGTaskSchedulerPermittedIdentifiers"] as? [String] == [
            "com.islanddevcrew.jovra.processing.overnight",
            "com.islanddevcrew.jovra.continued.*",
        ])
    }

    @Test("the microphone string says sound is optional and recording works without it")
    func microphoneString() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["NSMicrophoneUsageDescription"] as? String == Self.microphoneUsage)
        // The English InfoPlist.strings, which iOS shows instead of the Info.plist value.
        let localized = Bundle.main.localizedInfoDictionary?["NSMicrophoneUsageDescription"] as? String
        #expect(localized == nil || localized == Self.microphoneUsage)
        let english = try #require(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil,
                                                   localization: "en"))
        let table = try #require(NSDictionary(contentsOf: english) as? [String: String])
        #expect(table["NSMicrophoneUsageDescription"] == Self.microphoneUsage)
        #expect(table["NSHealthUpdateUsageDescription"] == nil)
    }

    @Test("permissions cover camera, microphone, Photos add-only and notifications; Apple Health has no case or route")
    func noHealthPermission() {
        #expect(Permission.allCases == [.camera, .microphone, .photosAdd, .notifications])
        let launchNames = AppDestination.catalog.map(\.info.launchName)
        #expect(launchNames.contains("sheet.permission.camera"))
        #expect(!launchNames.contains { $0.localizedCaseInsensitiveContains("health") })
    }

    @Test("the app bundle carries none of the Studio sample records")
    func noStudioSample() {
        for name in ["sync-map", "broll-catalog", "camera-invite", "delivered-artifact.film", "quote.accepted"] {
            #expect(Bundle.main.url(forResource: name, withExtension: "json") == nil, "\(name).json is bundled")
        }
        #expect(Bundle.main.url(forResource: "StudioSample", withExtension: nil) == nil)
    }
}
