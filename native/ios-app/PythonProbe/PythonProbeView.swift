import SwiftUI
import UIKit

struct PythonProbeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var output = "Not run yet"
    @State private var isRunning = false
    @State private var didRun = false
    #if POKI_PYTHON_PROBE
    private let isCILaunch = CommandLine.arguments.contains("-pokiPythonProbe")
    #else
    private let isCILaunch = false
    #endif

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Embedded CPython validation").font(.title2.bold())
                Text("Technical probe only. The app runs one fixed, bundled script; it does not accept or execute user-provided Python.")
                    .foregroundStyle(.secondary)
                Button(isRunning ? "Running…" : "Run fixed probe") { runProbe(writeReceipt: false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunning || didRun)
                ScrollView {
                    Text(output).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                Spacer()
            }
            .padding()
            .navigationTitle("Python Probe")
            .task(id: scenePhase) {
                // Simulator tests may pass the launch argument before the scene is foregrounded.
                guard isCILaunch, !didRun, scenePhase == .active,
                      UIApplication.shared.applicationState == .active else { return }
                runProbe(writeReceipt: true)
            }
        }
    }

    private func runProbe(writeReceipt: Bool) {
        guard !isRunning && !didRun else { return }
        isRunning = true
        let isForegroundAtStart = UIApplication.shared.applicationState == .active
        DispatchQueue.global(qos: .userInitiated).async {
            let raw = PythonProbeRunner.runBundledProbe()
            let rawData = raw.data(using: .utf8) ?? Data("{\"ok\":false,\"error\":\"Invalid UTF-8 result\"}".utf8)
            var resultObject = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any]
                ?? ["ok": false, "error": "Probe returned invalid JSON"]
            let isForeground = isForegroundAtStart
            resultObject["foreground"] = isForeground
            var finalData = (try? JSONSerialization.data(withJSONObject: resultObject, options: [.sortedKeys])) ?? rawData
            var display = String(data: finalData, encoding: .utf8) ?? "Probe returned unreadable output"
            if writeReceipt {
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("python-probe.json")
                do {
                    try finalData.write(to: url, options: .atomic)
                    display += "\n\nCI receipt: Documents/python-probe.json"
                } catch {
                    resultObject = ["ok": false, "foreground": isForeground,
                                    "error": "Could not write CI receipt: \(error.localizedDescription)"]
                    finalData = (try? JSONSerialization.data(withJSONObject: resultObject, options: [.sortedKeys])) ?? rawData
                    try? finalData.write(to: url, options: .atomic)
                    display = String(data: finalData, encoding: .utf8) ?? "Receipt write failed"
                }
            }
            DispatchQueue.main.async {
                output = display
                didRun = true
                isRunning = false
            }
        }
    }
}
