import Foundation
import JovraCore
import Testing
@testable import Jovra

/// T63 (ADR-0032): Sign in with Apple is off for v1. The build's own setting is read from the app this test is hosted
/// in, so these tests fail if `JOVRA_APPLE_SIGN_IN_ENABLED` is switched back on without the rest of ADR-0032's steps.

/// A profile exactly as an earlier build (T18, Sign in with Apple on) wrote it after "Continue with Apple" and
/// onboarding: `ProfileStore`'s sorted, pretty-printed JSON with `account` "apple".
private let earlierAppleProfileJSON = """
{
  "account" : "apple",
  "backhand" : "oneHanded",
  "goals" : [
    "serveConsistency",
    "matchStrategy"
  ],
  "handedness" : "left",
  "isSample" : false,
  "level" : "clubPlayer",
  "name" : "Sam",
  "usualFormat" : "doubles",
  "version" : 1
}
"""

private let earlierAppleIdentity = AppleIdentity(userID: "fixture.apple.user.0042", givenName: "Sam")

/// Fails the test if anything asks Apple: neither the sign-in sheet nor a credential-state check may run.
private struct AppleMustNotBeCalled: AppleSignInClient {
    @MainActor func signIn() async -> AppleSignInResult {
        Issue.record("Sign in with Apple was started with the setting off")
        return .cancelled
    }

    func credentialState(forUserID userID: String) async -> AppleCredentialState {
        Issue.record("Apple was asked for a credential state at launch with the setting off")
        return .revoked
    }
}

/// Counts credential-state checks, to show the gate is the setting and nothing else.
private final class CountingCredentialCheck: AppleSignInClient, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var count: Int { lock.withLock { calls } }

    @MainActor func signIn() async -> AppleSignInResult { .cancelled }

    func credentialState(forUserID userID: String) async -> AppleCredentialState {
        lock.withLock { calls += 1 }
        return .authorized
    }
}

/// The Keychain stand-in, recording every touch: at launch with the setting off it must not even be read.
private final class WatchedVault: AppleIdentityVault, @unchecked Sendable {
    private let lock = NSLock()
    private var identity: AppleIdentity?
    private var touches: [String] = []
    var log: [String] { lock.withLock { touches } }

    init(_ identity: AppleIdentity?) { self.identity = identity }

    func read() throws -> AppleIdentity? { lock.withLock { touches.append("read"); return identity } }
    func write(_ identity: AppleIdentity) throws { lock.withLock { touches.append("write"); self.identity = identity } }
    func delete() throws { lock.withLock { touches.append("delete"); identity = nil } }
    var stored: AppleIdentity? { lock.withLock { identity } }
}

/// A profile folder holding the earlier build's file, and the store over it.
private func earlierAppleProfile() throws -> (folder: URL, store: ProfileStore, vault: WatchedVault) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t63-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(earlierAppleProfileJSON.utf8).write(to: folder.appendingPathComponent(ProfileStore.fileName))
    let vault = WatchedVault(earlierAppleIdentity)
    return (folder, try ProfileStore(folder: folder, vault: vault), vault)
}

@Suite("Sign in with Apple is off for v1 (ADR-0032)")
@MainActor
struct AppleSignInOffTests {
    @Test("the built app's Info.plist says NO, so Welcome does not offer Continue with Apple")
    func builtSettingIsOff() {
        let info = Bundle.main.infoDictionary
        #expect(info?["JovraAppleSignInEnabled"] as? String == "NO", "ios/Config/Jovra.xcconfig sets NO for every configuration")
        #expect(!AppleSignInAvailability.isOffered(infoDictionary: info))
        #expect(!AppleSignInAvailability.isOffered())
    }

    @Test("the built app carries no Sign in with Apple entitlement")
    func noAppleEntitlement() throws {
        // The simulator build embeds its entitlements in the executable's __TEXT,__entitlements section.
        let executable = try #require(Bundle.main.executableURL)
        let binary = try Data(contentsOf: executable)
        #expect(binary.range(of: Data("com.apple.developer.applesignin".utf8)) == nil,
                "the entitlement is removed from ios/project.yml and Jovra.entitlements")
    }

    @Test("launch with the setting off never asks Apple, never touches the Keychain, and keeps an earlier Apple profile")
    func launchLeavesAnEarlierAppleProfileAlone() async throws {
        let (folder, store, vault) = try earlierAppleProfile()
        let file = folder.appendingPathComponent(ProfileStore.fileName)
        let bytesBefore = try Data(contentsOf: file)
        let modifiedBefore = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        let model = PlayerProfileModel(availability: .ready(store))
        // AppRoot's launch task, with this build's own setting.
        await model.checkAppleCredential(using: AppleMustNotBeCalled())

        let expected = PlayerProfile(name: "Sam", handedness: .left, backhand: .oneHanded, level: .clubPlayer,
                                     goals: [.serveConsistency, .matchStrategy], usualFormat: .doubles, account: .apple)
        #expect(model.profile == expected, "name and every other field load unchanged")
        #expect(!model.needsWelcome, "a saved profile still skips Welcome")
        #expect(WelcomeGate.initialRoute(for: model.state) == nil, "the launch opens the shell")
        #expect(vault.log.isEmpty, "the stored Apple identifier is not read, rewritten or deleted at launch")
        #expect(vault.stored == earlierAppleIdentity)
        #expect(try Data(contentsOf: file) == bytesBefore, "the profile file is not rewritten")
        #expect(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modifiedBefore)
        #expect(try store.load() == expected)
    }

    @Test("the launch check is gated by the setting alone: injected on, it asks Apple once and keeps an authorized profile")
    func launchCheckFollowsTheSetting() async throws {
        let (_, store, vault) = try earlierAppleProfile()
        let model = PlayerProfileModel(availability: .ready(store))

        await model.checkAppleCredential(using: AppleMustNotBeCalled(), isOffered: false)
        #expect(vault.log.isEmpty)

        let counting = CountingCredentialCheck()
        await model.checkAppleCredential(using: counting, isOffered: true)
        #expect(counting.count == 1)
        #expect(vault.log == ["read"])
        #expect(model.profile?.account == .apple, "an authorized credential changes nothing")
    }

    @Test("Delete all JOVRA data still removes an earlier Apple profile and its stored identifier")
    func eraserStillRemovesIt() async throws {
        let (folder, store, vault) = try earlierAppleProfile()
        let registry = DataEraserRegistry()
        registry.register(ProfileStoreKey.eraser(for: store))

        let results = await registry.eraseAll()

        #expect(results == [DataErasureResult(id: "profile", outcome: .erased)])
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(ProfileStore.fileName).path))
        #expect(vault.stored == nil)
    }
}
