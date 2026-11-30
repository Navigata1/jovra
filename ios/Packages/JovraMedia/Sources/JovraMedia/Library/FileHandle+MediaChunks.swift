import Foundation

extension FileHandle {
    /// Foundation can retain autoreleased read buffers until the surrounding file coordination
    /// or verification finishes. Release each buffer after its consumer has copied or hashed it.
    func forEachMediaChunk(checkingCancellation: Bool, _ consume: (Data) throws -> Void) throws {
        while true {
            let reachedEnd = try autoreleasepool {
                if checkingCancellation { try Task.checkCancellation() }
                guard let chunk = try read(upToCount: 1_048_576), !chunk.isEmpty else { return true }
                try consume(chunk)
                return false
            }
            if reachedEnd { return }
        }
    }
}
