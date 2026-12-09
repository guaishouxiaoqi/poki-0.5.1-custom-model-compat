import SwiftUI

struct ContentView: View {
    @ObservedObject var manager: ScreenCaptureManager

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("User-authorized, full-display capture")
                        .font(.title2.weight(.semibold))

                    Text("Start the system share picker, move to another app, then return here. This POC samples video only while it is in the background.")
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        Button {
                            manager.requestCapture()
                        } label: {
                            Label("Start capture", systemImage: "record.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(manager.isChoosing || manager.isCapturing)

                        Button {
                            manager.stopCapture()
                        } label: {
                            Label("Stop", systemImage: "stop.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!manager.isChoosing && !manager.isCapturing)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label(manager.statusText, systemImage: manager.isCapturing ? "dot.radiowaves.left.and.right" : "rectangle.dashed")
                            .font(.headline)
                        Text("Background samples received: \(manager.frameCount)")
                            .font(.subheadline.monospacedDigit())
                        if let frameInfo = manager.latestFrameInfo {
                            Text(frameInfo)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))

                    if let error = manager.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Group {
                        if let image = manager.latestFrame {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(alignment: .topLeading) {
                                    Text("Last frame sampled while this app was in the background")
                                        .font(.caption.weight(.semibold))
                                        .padding(8)
                                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                        .padding(10)
                                }
                        } else {
                            ContentUnavailableView(
                                "No frame yet",
                                systemImage: "rectangle.dashed",
                                description: Text("After starting capture, leave this app open in the background for a few seconds. The latest sampled frame will appear here when you return.")
                            )
                            .frame(minHeight: 260)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    Text("No audio, OCR, automated taps, cross-app control, network transfer, or persistent recording. Only the latest sampled image is kept in memory.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Screen Capture POC")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
