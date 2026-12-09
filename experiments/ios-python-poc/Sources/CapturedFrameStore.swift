import Foundation

struct CapturedFrame: Sendable {
    let jpegData: Data
    let width: Int
    let height: Int
}

/// A process-memory-only slot for the newest user-authorized frame.
final class CapturedFrameStore: @unchecked Sendable {
    static let maximumJPEGBytes = 8 * 1_024 * 1_024

    private let lock = NSLock()
    private var latestFrame: CapturedFrame?
    private var captureIsAuthorized = false

    func beginAuthorizedCapture() {
        lock.lock()
        latestFrame = nil
        captureIsAuthorized = true
        lock.unlock()
    }

    @discardableResult
    func store(jpegData: Data, width: Int, height: Int) -> Bool {
        guard !jpegData.isEmpty,
              jpegData.count <= Self.maximumJPEGBytes,
              width > 0,
              height > 0 else { return false }

        lock.lock()
        guard captureIsAuthorized else {
            lock.unlock()
            return false
        }
        latestFrame = CapturedFrame(jpegData: jpegData, width: width, height: height)
        lock.unlock()
        return true
    }

    func snapshot() -> CapturedFrame? {
        lock.lock()
        defer { lock.unlock() }
        return latestFrame
    }

    func clear() {
        lock.lock()
        latestFrame = nil
        captureIsAuthorized = false
        lock.unlock()
    }

    func endCapture() {
        lock.lock()
        captureIsAuthorized = false
        latestFrame = nil
        lock.unlock()
    }
}
