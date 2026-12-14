import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PythonProbeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("pythonProbe.userScript.v1") private var script = PythonProbeRunner.bundledProbeScript()
    @AppStorage("pythonProbe.userScriptName.v1") private var scriptName = "Bundled example"
    @State private var output = "Not run yet"
    @State private var isRunning = false
    @State private var didRun = PythonProbeRunner.hasRun()
    @State private var isImportingScript = false
    @State private var importError: String?
    private static let pythonFileType = UTType(filenameExtension: "py", conformingTo: .plainText) ?? .plainText
    #if POKI_PYTHON_PROBE
    private let isCILaunch = CommandLine.arguments.contains("-pokiPythonProbe")
    #else
    private let isCILaunch = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Python Script POC").font(.title2.bold())
            Text("Test build only. This is not a security sandbox; run only trusted code. There is no hard CPU or total runtime limit; one Poki tool request can wait up to three minutes. A timed-out device action may still finish, so check the phone before retrying. The interpreter runs once per app launch.")
                .font(.callout)
                .foregroundStyle(.orange)
            Text("iOS may suspend this in-process run after Poki leaves the foreground; long background loops are not supported yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Poki API: `poki.look()` reads screen text; `poki.do(actions, intent=...)` uses PokiCore action objects and existing approval rules. Only these two host tools are exposed—AScript OCR/image matching and iOS-specific APIs are not included. Limits: 20,000 UTF-8 script bytes, 100 look/do host requests, 20 actions per `do`, and 50 actions total.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Text("Python script").font(.headline)
            HStack(spacing: 10) {
                Button {
                    isImportingScript = true
                } label: {
                    Label("Load .py file", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .disabled(isRunning || didRun)
                Text(scriptName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            TextEditor(text: $script)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 230)
                .padding(8)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .disabled(isRunning || didRun)
                .accessibilityLabel("Python script editor")

            HStack {
                Button(isRunning ? "Running…" : "Run script") { runProbe(writeReceipt: false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunning || didRun || (!isCILaunch && script.utf8.count > 20_000))
                Button("Restore example") {
                    script = PythonProbeRunner.bundledProbeScript()
                    scriptName = "Bundled example"
                }
                    .buttonStyle(.bordered)
                    .disabled(isRunning || didRun)
                if !isCILaunch && script.utf8.count > 20_000 {
                    Text("Over 20,000 UTF-8 bytes").font(.caption).foregroundStyle(.red)
                }
            }

            Text("Output").font(.headline)
            ScrollView {
                Text(output).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            Spacer(minLength: 0)
        }
        .padding()
        .navigationTitle("Python Probe")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            // Simulator tests may pass the launch argument before the scene is foregrounded.
            guard isCILaunch, !didRun, scenePhase == .active,
                  UIApplication.shared.applicationState == .active else { return }
            runProbe(writeReceipt: true)
        }
        .fileImporter(
            isPresented: $isImportingScript,
            allowedContentTypes: [Self.pythonFileType],
            allowsMultipleSelection: false
        ) { result in
            do {
                let urls = try result.get()
                guard urls.count == 1, let url = urls.first else { throw PythonScriptFileError.wrongFileType }
                script = try Self.loadPythonSource(from: url)
                scriptName = url.lastPathComponent
                output = "Loaded \(scriptName). Tap Run script to execute it."
            } catch is CancellationError {
                // Dismissing the Files picker does not change the current script.
            } catch {
                importError = error.localizedDescription
            }
        }
        .alert("Couldn’t Load Python Script", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }

    private static func loadPythonSource(from url: URL) throws -> String {
        guard url.pathExtension.caseInsensitiveCompare("py") == .orderedSame else {
            throw PythonScriptFileError.wrongFileType
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count < 20_001 {
            let chunk = try handle.read(upToCount: 20_001 - data.count) ?? Data()
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard data.count <= 20_000 else { throw PythonScriptFileError.tooLarge }
        guard !data.contains(0) else { throw PythonScriptFileError.containsNUL }
        guard var source = String(data: data, encoding: .utf8) else { throw PythonScriptFileError.invalidUTF8 }
        if source.hasPrefix("\u{FEFF}") { source.removeFirst() }
        return source
    }

    private func runProbe(writeReceipt: Bool) {
        guard !isRunning && !didRun else { return }
        guard isCILaunch || script.utf8.count <= 20_000 else {
            output = "Script exceeds the 20,000 UTF-8 byte limit."
            return
        }
        isRunning = true
        let isForegroundAtStart = UIApplication.shared.applicationState == .active
        let source = isCILaunch ? "PROBE_CI = True\n" + PythonProbeRunner.bundledProbeScript() : script
        let bridge = PythonProbeHostBridge(model: model, useCIFixtures: isCILaunch)
        DispatchQueue.global(qos: .userInitiated).async {
            let raw = PythonProbeRunner.runScript(source) { name, argumentsJSON in
                String(bridge.call(name: String(name), argumentsJSON: String(argumentsJSON)))
            }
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

private enum PythonScriptFileError: LocalizedError {
    case wrongFileType
    case tooLarge
    case invalidUTF8
    case containsNUL

    var errorDescription: String? {
        switch self {
        case .wrongFileType: return "Choose a file with the .py extension."
        case .tooLarge: return "Python files must be 20,000 bytes or smaller."
        case .invalidUTF8: return "The Python file must use UTF-8 encoding."
        case .containsNUL: return "The Python file contains a NUL byte and cannot be run."
        }
    }
}

private final class PythonProbeHostBridge: @unchecked Sendable {
    private let model: AppModel
    private let useCIFixtures: Bool
    private let lock = NSLock()
    private var toolCalls = 0
    private var actionsSent = 0

    init(model: AppModel, useCIFixtures: Bool) {
        self.model = model
        self.useCIFixtures = useCIFixtures
    }

    func call(name: String, argumentsJSON: String) -> NSString {
        guard ["look", "do"].contains(name) else {
            return Self.errorJSON("Only look and do are available.")
        }
        lock.lock()
        guard toolCalls < 100 else {
            lock.unlock()
            return Self.errorJSON("This script reached its 100-call limit.")
        }
        toolCalls += 1
        lock.unlock()

        guard argumentsJSON.utf8.count <= 65_536,
              let data = argumentsJSON.data(using: .utf8),
              var arguments = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return Self.errorJSON("Poki host arguments must be valid JSON up to 64 KB.")
        }

        var actionCount = 0
        if name == "look" {
            guard Set(arguments.keys).isSubset(of: ["full", "pane", "picture"]),
                  arguments["full"] == nil || arguments["full"] is Bool,
                  arguments["pane"] == nil || ["left", "right", "auto"].contains(arguments["pane"] as? String ?? ""),
                  arguments["picture"] == nil || arguments["picture"] is Bool else {
                return Self.errorJSON("look accepts only full, pane, and picture options.")
            }
        } else {
            guard Set(arguments.keys).isSubset(of: ["actions", "intent", "app", "finish", "full", "note", "picture"]),
                  arguments["finish"] == nil || arguments["finish"] is Bool,
                  arguments["full"] == nil || arguments["full"] is Bool,
                  arguments["app"] == nil || arguments["app"] is String || arguments["app"] is Bool,
                  arguments["note"] == nil || arguments["note"] is String,
                  arguments["picture"] == nil || arguments["picture"] is Bool else {
                return Self.errorJSON("do contains an unsupported argument or value type.")
            }
            guard let actions = arguments["actions"] as? [Any], actions.count <= 20,
                  actions.allSatisfy({ $0 is [String: Any] }),
                  let intent = arguments["intent"] as? String,
                  !intent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, intent.count <= 160 else {
                return Self.errorJSON("do requires a non-empty intent and up to 20 action objects.")
            }
            if let note = arguments["note"] as? String, note.count > 500 {
                return Self.errorJSON("do note exceeds the 500-character limit.")
            }
            if let app = arguments["app"] as? String, app.count > 256 {
                return Self.errorJSON("do app name exceeds the 256-character limit.")
            }
            if actions.isEmpty, arguments["finish"] as? Bool != true,
               arguments["app"] == nil, arguments["note"] == nil {
                return Self.errorJSON("do needs actions, an app, finish=true, or a note.")
            }
            actionCount = actions.count
        }
        arguments["picture"] = false
        guard let sanitizedData = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]),
              let sanitizedArguments = String(data: sanitizedData, encoding: .utf8) else {
            return Self.errorJSON("Could not encode the validated Poki request.")
        }

        lock.lock()
        guard actionsSent + actionCount <= 50 else {
            lock.unlock()
            return Self.errorJSON("This script reached its 50-action limit.")
        }
        actionsSent += actionCount
        lock.unlock()

        if useCIFixtures {
            let text = name == "look" ? "POKI_PROBE_LOOK_OK" : "POKI_PROBE_DO_OK"
            return Self.json(["ok": true, "tool": name, "text": text, "is_error": false,
                              "waiting_for_owner": false, "app": "CI fixture", "truncated": false])
        }

        let reply = PythonProbeReply()
        let completed = DispatchSemaphore(value: 0)
        Task { @MainActor [model] in
            reply.set(await model.pythonProbeToolJSON(name: name, arguments: sanitizedArguments))
            completed.signal()
        }
        guard completed.wait(timeout: .now() + 180) == .success else {
            return Self.errorJSON("Poki tool request timed out after three minutes. A device action already sent may still finish; check the phone before retrying.")
        }
        return (reply.get() ?? "{\"ok\":false,\"text\":\"Missing Poki response\",\"is_error\":true}") as NSString
    }

    private static func errorJSON(_ message: String) -> NSString {
        json(["ok": false, "text": message, "is_error": true])
    }

    private static func json(_ value: [String: Any]) -> NSString {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false,\"text\":\"Response encoding failed\",\"is_error\":true}" as NSString
        }
        return string as NSString
    }
}

private final class PythonProbeReply: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    func set(_ value: String) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    func get() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
