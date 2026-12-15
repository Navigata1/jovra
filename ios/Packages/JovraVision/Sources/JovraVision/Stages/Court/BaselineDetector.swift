import JovraCore

/// Experimental V02 proposal for level, unobstructed end-court views only.
/// Input is display-oriented, tightly packed luma. Never apply a proposal automatically.
enum BaselineDetector {
    enum Refusal: Error { case invalidFrame, missingLines, inconsistentGeometry }

    private struct Stripe {
        var left: Int
        var right: Int
        var top: Int
        var bottom: Int
        var ends: [VideoPixel] {
            [left, right].map { VideoPixel(x: Double($0), y: Double(top + bottom) / 2) }
        }
    }

    static func detect(luma: [UInt8], width: Int, height: Int) throws -> Homography {
        guard (320...8192).contains(width), (180...8192).contains(height),
              luma.count == width * height else { throw Refusal.invalidFrame }
        let stripes = try paintedRows(luma, width: width, height: height)
        guard stripes.count == 4, stripes[3].bottom - stripes[0].top > height / 3,
              stripes[0].right - stripes[0].left < stripes[3].right - stripes[3].left else {
            throw Refusal.missingLines
        }
        let d = CourtGeometry.doublesHalfWidth, s = CourtGeometry.singlesHalfWidth
        let length = CourtGeometry.halfLength, service = CourtGeometry.serviceLine
        func corners(_ half: Double, _ depth: Double) -> [CourtPoint] {
            [depth, -depth].flatMap { y in [-half, half].map { CourtPoint(x: $0, y: y) } }
        }
        let tapped = corners(d, length)
        guard let fit = try? Homography.fit(image: stripes[0].ends + stripes[3].ends, court: tapped)
        else { throw Refusal.inconsistentGeometry }
        let independent = zip(corners(s, service), stripes[1].ends + stripes[2].ends)
            .map { CalibrationObservation(court: $0, pixel: $1) }
        let check = CalibrationCheck(homography: fit, tapped: tapped, observations: independent, frameHeight: height)
        guard check.verdict == .good else { throw Refusal.inconsistentGeometry }
        // Service rows alone can agree with an unrelated pattern of horizontal bars.
        // Require narrow bright support along both projected sidelines away from the baselines.
        for x in [-d, d] {
            let radius = max(2, width / 480)
            var supported = 0
            for sample in 1...19 {
                let point = CourtPoint(x: x, y: length * (Double(sample) / 10 - 1))
                guard let p = fit.project(point), p.x >= Double(radius * 3), p.x < Double(width - radius * 3 - 1),
                      p.y >= 0, p.y < Double(height - 1) else { throw Refusal.inconsistentGeometry }
                let i = Int(p.y.rounded()) * width + Int(p.x.rounded())
                if luma[i - 3 * radius] < 190, luma[i + 3 * radius] < 190,
                   luma[(i - radius)...(i + radius)].contains(where: { $0 >= 190 }) {
                    supported += 1
                }
            }
            guard supported >= 15 else { throw Refusal.inconsistentGeometry }
        }
        return fit
    }

    private static func paintedRows(_ pixels: [UInt8], width: Int, height: Int) throws -> [Stripe] {
        var rows = [Stripe]()
        let tolerance = max(2, width / 240)
        for y in 0..<height {
            var start = 0
            for x in 0...width {
                if x < width && pixels[y * width + x] >= 190 { continue }
                defer { start = x + 1 }
                guard x - start >= width / 5 else { continue }
                guard start > 0, x < width, y > 0, y < height - 1 else { throw Refusal.missingLines }
                if let last = rows.last, y == last.bottom + 1,
                   abs(last.left - start) <= tolerance, abs(last.right - (x - 1)) <= tolerance {
                    guard y - last.top < max(3, height / 45) else { throw Refusal.missingLines }
                    rows[rows.count - 1].bottom = y
                } else {
                    guard rows.count < 4 else { throw Refusal.missingLines }
                    rows.append(Stripe(left: start, right: x - 1, top: y, bottom: y))
                }
            }
        }
        return rows
    }
}
