import SwiftUI
import WebKit

struct ContentView: View {
    private let isCI = ProcessInfo.processInfo.arguments.contains("-pokiPyodideCI")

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

            POCWebView(isCI: isCI)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(Color(uiColor: .systemBackground))
    }
}

private struct POCWebView: UIViewRepresentable {
    let isCI: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isCI: isCI)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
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

        init(isCI: Bool) {
            host = PokiHost(isCI: isCI)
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
    }
}
