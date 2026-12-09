import Combine
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ScreenCaptureManager: NSObject, ObservableObject, SCContentSharingPickerObserver, SCStreamDelegate {
    @Published private(set) var isChoosing = false
    @Published private(set) var isCapturing = false
    @Published private(set) var frameCount = 0
    @Published private(set) var latestFrame: UIImage?
    @Published private(set) var latestFrameInfo: String?
    @Published private(set) var errorMessage: String?

    private var stream: SCStream?
    private var sampleOutput: ScreenSampleOutput?
    private var appIsBackgrounded = false

    var statusText: String {
        if isChoosing { return "Waiting for the system picker" }
        if isCapturing { return "Sharing is active; frames are sampled only in the background" }
        return "Capture is stopped"
    }

    func requestCapture() {
        guard !isChoosing, !isCapturing else { return }
        let picker = SCContentSharingPicker.shared
        guard picker.isAvailable else {
            errorMessage = "The system content-sharing picker is unavailable on this device or OS version."
            return
        }

        var configuration = SCContentSharingPickerConfiguration()
        configuration.showsMicrophoneControl = false
        configuration.showsCameraControl = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true

        isChoosing = true
        errorMessage = nil
        frameCount = 0
        latestFrame = nil
        latestFrameInfo = nil
        picker.present(using: .display)
    }

    func updateScenePhase(_ phase: ScenePhase) {
        appIsBackgrounded = (phase == .background)
        sampleOutput?.setAcceptingFrames(appIsBackgrounded)
    }

    func stopCapture() {
        guard let currentStream = stream else {
            finishCapture(error: nil)
            return
        }
        sampleOutput?.setAcceptingFrames(false)
        Task {
            do {
                try await currentStream.stopCapture()
                finishCapture(error: nil)
            } catch {
                finishCapture(error: "Could not stop capture: \(error.localizedDescription)")
            }
        }
    }

    private func startCapture(using filter: SCContentFilter) {
        guard isChoosing else { return }
        guard filter.style == .display else {
            finishCapture(error: "The picker did not return a full-display selection.")
            return
        }

        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = false
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let output = ScreenSampleOutput { [weak self] data, width, height in
            Task { @MainActor [weak self] in
                guard let self, let image = UIImage(data: data) else { return }
                self.latestFrame = image
                self.frameCount += 1
                self.latestFrameInfo = "\(width) × \(height) px · \(Date.now.formatted(date: .omitted, time: .standard))"
            }
        }
        output.setAcceptingFrames(appIsBackgrounded)

        let newStream = SCStream(filter: filter, configuration: configuration, delegate: self)
        stream = newStream
        sampleOutput = output

        do {
            try newStream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        } catch {
            finishCapture(error: "Could not attach the screen-frame output: \(error.localizedDescription)")
            return
        }

        Task {
            do {
                try await newStream.startCapture()
                guard stream === newStream else { return }
                isChoosing = false
                isCapturing = true
                errorMessage = nil
                sampleOutput?.setAcceptingFrames(appIsBackgrounded)
            } catch {
                finishCapture(error: "Could not start the screen stream: \(error.localizedDescription)")
            }
        }
    }

    private func finishCapture(error: String?) {
        sampleOutput?.setAcceptingFrames(false)
        sampleOutput = nil
        stream = nil
        isChoosing = false
        isCapturing = false
        errorMessage = error
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            guard self.isChoosing else { return }
            self.finishCapture(error: nil)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in
            self.startCapture(using: filter)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            if self.isChoosing {
                self.finishCapture(error: "The system picker could not start: \(error.localizedDescription)")
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            let userStopped = (error as? SCStreamError)?.code == .userStopped
            self.finishCapture(error: userStopped ? nil : "The screen stream stopped: \(error.localizedDescription)")
        }
    }
}

private final class ScreenSampleOutput: NSObject, SCStreamOutput {
    let queue = DispatchQueue(label: "nz.zheha.screencapturepoc.frames", qos: .userInitiated)

    private let imageContext = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private let onFrame: (Data, Int, Int) -> Void
    private var acceptsFrames = false
    private var lastAcceptedTime: TimeInterval = 0

    init(onFrame: @escaping (Data, Int, Int) -> Void) {
        self.onFrame = onFrame
        super.init()
    }

    func setAcceptingFrames(_ value: Bool) {
        lock.lock()
        acceptsFrames = value
        lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferDataIsReady(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let shouldAccept = acceptsFrames && now - lastAcceptedTime >= 1.0
        if shouldAccept { lastAcceptedTime = now }
        lock.unlock()
        guard shouldAccept else { return }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = imageContext.createCGImage(image, from: image.extent) else { return }

        let outputData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(outputData, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.55] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }

        onFrame(outputData as Data, CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer))
    }
}
