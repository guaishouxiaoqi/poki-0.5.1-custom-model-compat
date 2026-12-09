import SwiftUI
import WebKit

struct ContentView: View {
    private let isCI = ProcessInfo.processInfo.arguments.contains("-pokiPyodideCI")
    @State private var capturedFrameStore = CapturedFrameStore()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Poki Python POC")
                    .font(.headline)
                Spacer()
                Text("Pyodide 0.29.3")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

#if targetEnvironment(simulator)
            Text("模拟器 SDK 不提供 ScreenCaptureKit；这里只验证 screen.capture() 与 screen.recognize_text() 在无授权帧时拒绝访问，并用内存合成样图验证本机 Vision OCR。真实授权画面 OCR 需在 iOS 27+ iPhone 上测试。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
#else
            if #available(iOS 27.0, *) {
                ScreenCaptureControls(frameStore: capturedFrameStore)
            } else {
                Text("屏幕共享 API 需要 iOS 27 或更新版本；Python 脚本仍可在较早系统运行。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
#endif

            POCWebView(isCI: isCI, capturedFrameStore: capturedFrameStore)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(Color(uiColor: .systemBackground))
    }
}

#if !targetEnvironment(simulator)
@available(iOS 27.0, *)
private struct ScreenCaptureControls: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var manager: ScreenCaptureManager

    init(frameStore: CapturedFrameStore) {
        _manager = StateObject(wrappedValue: ScreenCaptureManager(frameStore: frameStore))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    if manager.isChoosing || manager.isCapturing {
                        manager.stopCapture()
                    } else {
                        manager.requestCapture()
                    }
                } label: {
                    Text(manager.isStopping ? "正在停止…" : (manager.isChoosing || manager.isCapturing ? "停止并清除" : "开始屏幕共享"))
                }
                .buttonStyle(.borderedProminent)
                .disabled(manager.isStopping)
                .accessibilityHint("开始后会打开苹果系统的全屏共享选择器")

                Text(manager.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let latestFrameInfo = manager.latestFrameInfo {
                Text("最近画面：\(latestFrameInfo)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let errorMessage = manager.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("确认系统选择器中的整个屏幕共享后，切到其他 App 停留片刻，再返回运行 Python。仅在本 POC 处于后台时每秒最多采一帧；screen.recognize_text() 按需用 iOS Vision 在本机识别最近一帧，只返回文字。停止共享会清除内存帧。无音频、点击、网络传送或持久录制。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground))
        .onAppear { manager.updateScenePhase(scenePhase) }
        .onChange(of: scenePhase) { _, phase in manager.updateScenePhase(phase) }
    }
}
#endif

private struct POCWebView: UIViewRepresentable {
    let isCI: Bool
    let capturedFrameStore: CapturedFrameStore

    func makeCoordinator() -> Coordinator {
        Coordinator(isCI: isCI, capturedFrameStore: capturedFrameStore)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        NSLog("[PokiPythonPOC] creating WebView, ci=\(isCI), args=\(ProcessInfo.processInfo.arguments)")
        configuration.websiteDataStore = .default()
        configuration.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: "poki-poc")
        configuration.userContentController.addScriptMessageHandler(
            context.coordinator.host,
            contentWorld: .page,
            name: "poki"
        )

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isInspectable = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.backgroundColor = UIColor.systemBackground
        webView.isOpaque = false

        var components = URLComponents(string: "poki-poc://app/Web/index.html")!
        if isCI {
            components.queryItems = [URLQueryItem(name: "ci", value: "1")]
        }
        webView.load(URLRequest(url: components.url!))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let schemeHandler = BundleSchemeHandler(root: Bundle.main.resourceURL!)
        let host: PokiHost

        init(isCI: Bool, capturedFrameStore: CapturedFrameStore) {
            host = PokiHost(isCI: isCI, capturedFrameStore: capturedFrameStore)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url,
                  url.scheme == "poki-poc",
                  url.host == "app" else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            NSLog("[PokiPythonPOC] navigation finished: \(webView.url?.absoluteString ?? "(nil)")")
            webView.evaluateJavaScript("JSON.stringify({readyState:document.readyState,hasPyodide:typeof window.loadPyodide==='function',status:document.getElementById('status')?.textContent})") { value, error in
                if let error {
                    NSLog("[PokiPythonPOC] page probe failed: \(error)")
                } else {
                    NSLog("[PokiPythonPOC] page probe: \(String(describing: value))")
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            NSLog("[PokiPythonPOC] navigation failed: \(error)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            NSLog("[PokiPythonPOC] provisional navigation failed: \(error)")
        }
    }
}
