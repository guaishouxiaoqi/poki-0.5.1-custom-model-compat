#if !targetEnvironment(simulator)
import Combine
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

@available(iOS 27.0, *)
@MainActor
final class ScreenCaptureManager: NSObject, ObservableObject, SCContentSharingPickerObserver, SCStreamDelegate {
    @Published private(set) var isChoosing = false
    @Published private(set) var isCapturing = false
    @Published private(set) var isStopping = false
    @Published private(set) var frameCount = 0
    @Published private(set) var latestFrameInfo: String?
    @Published private(set) var errorMessage: String?

    private let frameStore: CapturedFrameStore
    private var stream: SCStream?
    private var sampleOutput: ScreenSampleOutput?
    private var appIsBackgrounded = false
    private var stopRequested = false

    init(frameStore: CapturedFrameStore) {
        self.frameStore = frameStore
        super.init()
    }

    var statusText: String {
        if isStopping { return "正在停止共享并清除内存画面。" }
        if isChoosing { return "等待你在 Apple 系统窗口中确认共享整个屏幕。" }
        if isCapturing {
            return "共享已开启；仅本 POC 在后台时采样，每秒最多 1 帧。已接收 \(frameCount) 帧。"
        }
        return "尚未共享屏幕。Python 只能读取已授权采集到的最近一帧。"
    }

    func requestCapture() {
        guard !isChoosing, !isCapturing, stream == nil else { return }
        let picker = SCContentSharingPicker.shared
        guard picker.isAvailable else {
            errorMessage = "此设备或系统版本暂不可用苹果屏幕共享选择器。"
            return
        }

        stopRequested = false
        frameStore.clear()
        frameCount = 0
        latestFrameInfo = nil
        errorMessage = nil

        var configuration = SCContentSharingPickerConfiguration()
        configuration.showsMicrophoneControl = false
        configuration.showsCameraControl = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true

        isChoosing = true
        picker.present(using: .display)
    }

    func updateScenePhase(_ phase: ScenePhase) {
        appIsBackgrounded = (phase == .background)
        sampleOutput?.setAcceptingFrames(appIsBackgrounded)
    }

    func stopCapture() {
        guard !isStopping else { return }
        guard let currentStream = stream else {
            finishCapture(error: nil)
            return
        }
        sampleOutput?.setAcceptingFrames(false)
        stopRequested = true
        isStopping = true
        frameStore.endCapture()
        Task {
            do {
                try await currentStream.stopCapture()
                finishCapture(error: nil)
            } catch {
                guard stream === currentStream else { return }
                finishCapture(error: "停止屏幕共享失败：\(error.localizedDescription)")
            }
        }
    }

    private func startCapture(using filter: SCContentFilter) {
        guard isChoosing else { return }
        guard filter.style == .display else {
            finishCapture(error: "系统选择器没有返回整个屏幕的共享选择。")
            return
        }
        frameStore.beginAuthorizedCapture()

        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = false

        let output = ScreenSampleOutput { [weak self, frameStore] data, width, height in
            guard frameStore.store(jpegData: data, width: width, height: height) else {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "画面超过 POC 的 8 MiB 单帧上限，未交给 Python。"
                }
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.frameCount += 1
                self.latestFrameInfo = "\(width) × \(height) px · JPEG · 仅内存"
            }
        }
        output.setAcceptingFrames(appIsBackgrounded)

        let newStream = SCStream(filter: filter, configuration: configuration, delegate: self)
        stream = newStream
        sampleOutput = output

        do {
            try newStream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        } catch {
            finishCapture(error: "连接屏幕画面输出失败：\(error.localizedDescription)")
            return
        }

        Task {
            do {
                try await newStream.startCapture()
                guard stream === newStream else { return }
                guard !stopRequested else { return }
                isChoosing = false
                isCapturing = true
                errorMessage = nil
                sampleOutput?.setAcceptingFrames(appIsBackgrounded)
            } catch {
                finishCapture(error: "启动屏幕共享失败：\(error.localizedDescription)")
            }
        }
    }

    private func finishCapture(error: String?) {
        sampleOutput?.setAcceptingFrames(false)
        sampleOutput = nil
        stream = nil
        frameStore.endCapture()
        frameCount = 0
        latestFrameInfo = nil
        isChoosing = false
        isCapturing = false
        isStopping = false
        stopRequested = false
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
                self.finishCapture(error: "系统屏幕共享选择器启动失败：\(error.localizedDescription)")
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            let userStopped = (error as? SCStreamError)?.code == .userStopped
            self.finishCapture(error: userStopped ? nil : "屏幕共享已停止：\(error.localizedDescription)")
        }
    }
}

@available(iOS 27.0, *)
private final class ScreenSampleOutput: NSObject, SCStreamOutput {
    let queue = DispatchQueue(label: "nz.zheha.poki.pythonpoc.frames", qos: .userInitiated)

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
#endif
