import AppKit
import SwiftUI
import WebKit

@MainActor
private final class Console: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var address = ""
    @Published var status = "填写服务器地址，或连接游戏客户端启动的本机服务。"
    private let dataFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/TongHuaKui", isDirectory: true)
    private var adminURL: URL?
    let webView = WKWebView()

    override init() {
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func connect() {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = input.contains("://") ? input : "http://" + input
        guard var parts = URLComponents(string: raw),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else {
            status = "请输入有效的 HTTP 或 HTTPS 服务器地址。"
            return
        }
        parts.path = "/admin.html"
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { return }
        adminURL = url
        status = "正在连接 \(host)…"
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func connectLocal() {
        guard let endpoint = try? String(contentsOf: dataFolder.appendingPathComponent("desktop-server.url"), encoding: .utf8) else {
            status = "请先在同花损游戏客户端留空服务器地址并登录，以启动本机服务。"
            return
        }
        let local = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: local), parts.scheme == "http",
              parts.host == "127.0.0.1", let port = parts.port, (1...65535).contains(port) else {
            status = "找不到有效的本机服务地址。"
            return
        }
        address = local
        connect()
    }

    func revealLocalKey() {
        let key = dataFolder.appendingPathComponent("admin-key.txt")
        guard FileManager.default.fileExists(atPath: key.path) else {
            status = "此 Mac 上尚未生成本机管理密钥。"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([key])
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let adminURL else { decisionHandler(.cancel); return }
        let sameOrigin = url.scheme == adminURL.scheme && url.host == adminURL.host && url.port == adminURL.port
        decisionHandler(sameOrigin && url.path == "/admin.html" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        status = "已载入控制台。请使用该服务器的管理密钥鉴权。"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { status = error.localizedDescription }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { status = error.localizedDescription }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame, let window = webView.window else { completionHandler(false); return }
        let alert = NSAlert()
        alert.messageText = "确认管理操作"
        alert.informativeText = message
        alert.addButton(withTitle: "确认")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }
}

private struct ConsolePage: NSViewRepresentable {
    let console: Console
    func makeNSView(context: Context) -> WKWebView { console.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

private struct ConsoleView: View {
    @StateObject private var console = Console()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("服务器地址，例如 https://game.example.com", text: $console.address)
                    .textFieldStyle(.roundedBorder).onSubmit(console.connect)
                Button("连接", action: console.connect)
                Button("连接本机游戏", action: console.connectLocal)
                Button("定位本机密钥", action: console.revealLocalKey)
            }.padding(10)
            Text(console.status).font(.caption).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.bottom, 8)
            Divider()
            ConsolePage(console: console)
        }.frame(minWidth: 900, minHeight: 620)
    }
}

@main
struct AdminApp: App {
    var body: some Scene {
        WindowGroup("同花损管理器") { ConsoleView() }
    }
}
