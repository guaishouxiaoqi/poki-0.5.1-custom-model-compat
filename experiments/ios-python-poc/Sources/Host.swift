import Foundation
import UIKit
import WebKit

final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              url.scheme == "poki-poc",
              url.host == "app" else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        NSLog("[PokiPythonPOC] resource request: \(url.absoluteString)")

        let components = url.pathComponents.filter { $0 != "/" }
        guard !components.isEmpty,
              components.allSatisfy({ $0 != "." && $0 != ".." }) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let fileURL = root.appendingPathComponent(components.joined(separator: "/")).standardizedFileURL
        guard fileURL.path.hasPrefix(root.path + "/") else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }

        do {
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            NSLog("[PokiPythonPOC] resource loaded: \(fileURL.lastPathComponent), bytes=\(data.count)")
            let mimeType = Self.mimeType(for: fileURL.pathExtension)
            var headers = [
                "Content-Type": mimeType,
                "Content-Length": String(data.count),
                "Access-Control-Allow-Origin": "*",
                "Cache-Control": "no-store"
            ]
            if let encoding = Self.textEncoding(for: fileURL.pathExtension) {
                headers["Content-Type"] = "\(mimeType); charset=\(encoding)"
            }
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                throw URLError(.badServerResponse)
            }
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            NSLog("[PokiPythonPOC] resource failed: \(fileURL.path), error=\(error)")
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private static func mimeType(for extensionName: String) -> String {
        switch extensionName.lowercased() {
        case "html": return "text/html"
        case "js", "mjs": return "text/javascript"
        case "css": return "text/css"
        case "json": return "application/json"
        case "wasm": return "application/wasm"
        case "zip": return "application/zip"
        case "py", "txt": return "text/plain"
        case "png": return "image/png"
        default: return "application/octet-stream"
        }
    }

    private static func textEncoding(for extensionName: String) -> String? {
        ["html", "js", "mjs", "css", "json", "py", "txt"].contains(extensionName.lowercased()) ? "utf-8" : nil
    }
}

final class PokiHost: NSObject, WKScriptMessageHandlerWithReply {
    private let isCI: Bool
    private let capturedFrameStore: CapturedFrameStore
    private let scriptKey = "pokiPythonPOC.userScript.v1"
    private let maxScriptCharacters = 20_000

    init(isCI: Bool, capturedFrameStore: CapturedFrameStore) {
        self.isCI = isCI
        self.capturedFrameStore = capturedFrameStore
        NSLog("[PokiPythonPOC] host initialized, ci=\(isCI)")
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.name == "poki",
              let body = message.body as? [String: Any],
              let method = body["method"] as? String,
              let payload = body["payload"] as? [String: Any] else {
            replyHandler(["error": "Invalid host request"], nil)
            return
        }
        NSLog("[PokiPythonPOC] host request: \(method)")

        switch method {
        case "load_script":
            replyHandler(UserDefaults.standard.string(forKey: scriptKey) ?? bundledSample(), nil)

        case "get_ci_script":
            guard isCI else {
                replyHandler(["error": "CI script is only available in the CI launch mode"], nil)
                return
            }
            replyHandler(bundledCISample(), nil)

        case "save_script":
            guard let source = payload["source"] as? String,
                  source.count <= maxScriptCharacters else {
                replyHandler(["error": "Script must be UTF-8 text under 20,000 characters"], nil)
                return
            }
            UserDefaults.standard.set(source, forKey: scriptKey)
            replyHandler(["saved": true], nil)

        case "get_info":
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
            replyHandler([
                "host": "Poki Python POC",
                "apiVersion": 3,
                "mode": "isolated-poc",
                "appVersion": version,
                "iosVersion": UIDevice.current.systemVersion
            ], nil)

        case "screen_capture":
            guard let frame = capturedFrameStore.snapshot() else {
                replyHandler([
                    "available": false,
                    "message": "No user-authorized screen frame is available. Start sharing from the native POC controls, confirm Apple's full-display picker, switch to another app briefly, then return."
                ], nil)
                return
            }
            replyHandler([
                "available": true,
                "imageBase64": frame.jpegData.base64EncodedString(),
                "mimeType": "image/jpeg",
                "width": frame.width,
                "height": frame.height
            ], nil)

        case "screen_recognize_text":
            guard let frame = capturedFrameStore.snapshot() else {
                replyHandler([
                    "available": false,
                    "message": "No user-authorized screen frame is available. Start sharing from the native POC controls, confirm Apple's full-display picker, switch to another app briefly, then return and call screen.recognize_text()."
                ], nil)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let lines = try LocalScreenOCR.recognize(jpegData: frame.jpegData)
                    DispatchQueue.main.async {
                        replyHandler(["available": true, "lines": lines.map(\.bridgeValue)], nil)
                    }
                } catch {
                    DispatchQueue.main.async {
                        replyHandler(["error": "On-device text recognition failed: \(error.localizedDescription)"], nil)
                    }
                }
            }

        case "ci_ocr_fixture":
            guard isCI else {
                replyHandler(["error": "The in-memory OCR fixture is only available in CI launch mode"], nil)
                return
            }
            let fixture: Data
            do {
                fixture = try LocalScreenOCR.makeInMemoryTestJPEG()
            } catch {
                replyHandler(["error": error.localizedDescription], nil)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let lines = try LocalScreenOCR.recognize(jpegData: fixture)
                    DispatchQueue.main.async {
                        replyHandler(["lines": lines.map(\.bridgeValue)], nil)
                    }
                } catch {
                    DispatchQueue.main.async {
                        replyHandler(["error": "In-memory Vision OCR fixture failed: \(error.localizedDescription)"], nil)
                    }
                }
            }

        case "echo":
            let text = payload["message"] as? String ?? ""
            guard text.utf8.count <= 256 else {
                replyHandler(["error": "Echo message is limited to 256 bytes"], nil)
                return
            }
            replyHandler(["echo": text], nil)

        case "log":
            let text = payload["message"] as? String ?? ""
            print("[PokiPythonPOC script] \(String(text.prefix(512)))")
            replyHandler(["logged": true], nil)

        case "ci_result":
            guard isCI else {
                replyHandler(["error": "CI receipts are disabled outside CI launch mode"], nil)
                return
            }
            let receipt: [String: Any] = [
                "ok": payload["ok"] as? Bool ?? false,
                "runtime": payload["runtime"] as? String ?? "",
                "hostRoundTrip": payload["hostRoundTrip"] as? Bool ?? false,
                "hostChecks": payload["hostChecks"] as? [String: Bool] ?? [:],
                "platform": "ios",
                "iosVersion": UIDevice.current.systemVersion,
                "output": String((payload["output"] as? String ?? "").prefix(8_192)),
                "error": payload["error"] as? String ?? ""
            ]
            do {
                let data = try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys])
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try data.write(to: documents.appendingPathComponent("pyodide-poc-receipt.json"), options: .atomic)
                replyHandler(["saved": true], nil)
            } catch {
                replyHandler(["error": "Could not write CI receipt: \(error.localizedDescription)"], nil)
            }

        default:
            replyHandler(["error": "Host method is not allow-listed"], nil)
        }
    }

    private func bundledSample() -> String {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "py", subdirectory: "Web"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            return "print('Sample script is missing from this build')"
        }
        return source
    }

    private func bundledCISample() -> String {
        guard let url = Bundle.main.url(forResource: "ci_sample", withExtension: "py", subdirectory: "Web"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            return "print('CI sample script is missing from this build')"
        }
        return source
    }
}
