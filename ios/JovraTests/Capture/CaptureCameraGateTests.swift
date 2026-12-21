import Testing
@testable import Jovra

/// W2-06: what the capture route does about camera access before framing (screen spec S05, "Camera denied /
/// restricted"). Only the camera decides; a camera that is not allowed is a designed state with a way
/// forward, never an endless "Preparing your recording".
@Suite("Capture camera gate")
struct CaptureCameraGateTests {
    @Test("an allowed camera records, on the iPhone and with the simulator fixture")
    func authorizedRecords() {
        #expect(CaptureCameraGate(camera: .authorized, explained: false, usesFixture: false) == .record)
        #expect(CaptureCameraGate(camera: .authorized, explained: true, usesFixture: true) == .record)
    }

    @Test("a camera iOS has not asked about is explained first, then Apple's prompt")
    func notDeterminedIsExplainedOnce() {
        #expect(CaptureCameraGate(camera: .notDetermined, explained: false, usesFixture: false) == .explain)
        #expect(CaptureCameraGate(camera: .notDetermined, explained: true, usesFixture: false) == .blocked(.notAllowed),
                "closing the explanation without allowing shows the card, not the sheet again or a spinner")
    }

    @Test("the simulator fixture never asks iOS: an undecided camera records the fixture")
    func fixtureNeverAsks() {
        #expect(CaptureCameraGate(camera: .notDetermined, explained: false, usesFixture: true) == .record)
    }

    @Test("a denied or restricted camera blocks recording with a card, fixture or not",
          arguments: [true, false])
    func deniedAndRestrictedBlock(usesFixture: Bool) {
        #expect(CaptureCameraGate(camera: .denied, explained: false, usesFixture: usesFixture) == .blocked(.denied))
        #expect(CaptureCameraGate(camera: .restricted, explained: true, usesFixture: usesFixture) == .blocked(.restricted))
    }

    @Test("denied: camera access is needed, open iOS Settings, or import a video")
    func deniedCard() {
        let block = CaptureCameraBlock.denied
        #expect(block.title == "Camera access is needed to record")
        #expect(block.message == "Turn on Camera for JOVRA in iOS Settings to record. You can still import videos you already have.")
        #expect(block.primary == .openSettings)
        #expect(block.offersImport)
    }

    @Test("restricted: nothing in iOS Settings can change it, so only Import is offered")
    func restrictedCard() {
        let block = CaptureCameraBlock.restricted
        #expect(block.title == "Camera access is restricted on this iPhone")
        #expect(block.message.contains("You can still import videos you already have."))
        #expect(block.primary == nil)
        #expect(block.offersImport)
    }

    @Test("not allowed yet: the card asks again through JOVRA's explanation, never a fake system prompt")
    func notAllowedCard() {
        let block = CaptureCameraBlock.notAllowed
        #expect(block.title == "Camera access is needed to record")
        #expect(block.primary == .allowCamera)
        #expect(block.offersImport)
    }
}
