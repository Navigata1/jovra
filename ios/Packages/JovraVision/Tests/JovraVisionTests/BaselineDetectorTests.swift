import Testing
import JovraCore
@testable import JovraVision

struct BaselineDetectorTests {
    // Synthetic trapezoid, width halves at the far end. Service rows calculated independently.
    private func scene(services: Bool = true, sidelines: Bool = true, offset: Int = 0) -> [UInt8] {
        var pixels = [UInt8](repeating: 50, count: 1280 * 720)
        func line(_ y: Int, _ half: Int) {
            for x in (640-half)...(640+half) { pixels[y * 1280 + x] = 235 }
        }
        line(660, 480)
        line(60, 240)
        if services {
            line(138 + offset, 204)
            line(435, 293)
        }
        if sidelines {
            for y in 60...660 {
                let half = 240 + Int((Double(y - 60) * 0.4).rounded())
                pixels[y * 1280 + 640 - half] = 235
                pixels[y * 1280 + 640 + half] = 235
            }
        }
        return pixels
    }

    @Test func fitsPerspectiveAndUsesIndependentServiceLines() throws {
        let fit = try BaselineDetector.detect(luma: scene(), width: 1280, height: 720)
        let centre = try #require(fit.project(CourtPoint(x: 0, y: 0)))
        #expect(abs(centre.x - 640) < 1)
        #expect(abs(centre.y - 260) < 1)
    }

    @Test func rejectsFourIsolatedHorizontalBars() {
        #expect(throws: BaselineDetector.Refusal.self) {
            try BaselineDetector.detect(luma: scene(sidelines: false), width: 1280, height: 720)
        }
    }

    @Test func refusesIncompleteOrInconsistentEvidence() {
        for input in [scene(services: false), scene(offset: 16), [], [UInt8](repeating: 230, count: 1280 * 720)] {
            #expect(throws: BaselineDetector.Refusal.self) {
                try BaselineDetector.detect(luma: input, width: 1280, height: 720)
            }
        }
    }
}
