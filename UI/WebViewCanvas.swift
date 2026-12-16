import SwiftUI
import WebKit

/// P7 — 多 webview 容器
/// iPhone：tab strip 切换，单 webview 全屏；支持刷新 / 加载进度 / 全屏查看
/// iPad：自由浮动（占位，未来扩展）
struct WebViewCanvas: View {
    @Environment(AppEnvironment.self) private var env
    let initialWebView: WebViewState
    let config: ClientConfig
    let instance: ClientInstance

    @State private var webViewIds: [UUID] = []
    @State private var focusedId: UUID?
    @State private var isFullscreen = false

    private var allWebViews: [WebViewState] {
        env.store.data.webViews
            .filter { $0.clientInstanceId == instance.id }
            .sorted { $0.indexInConfig < $1.indexInConfig }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let id = focusedId, let wv = allWebViews.first(where: { $0.id == id }) {
                WebViewPane(
                    webView: wv, instance: instance, config: config,
                    isFullscreen: $isFullscreen,
                    onClose: { closeWebView(wv.id) }
                )
            } else {
                ContentUnavailableView(
                    "No WebView",
                    systemImage: "safari",
                    description: Text("Tap + to open")
                )
                .frame(maxHeight: .infinity)
            }
        }
        .toolbar(isFullscreen ? .hidden : .visible, for: .navigationBar)
        // 底部浮动 tab 胶囊：只在多 tab 时出现（单 tab 无切换需求，"+" 已在右上角），
        // 悬浮于内容之上，不再占一条通栏底栏
        .overlay(alignment: .bottom) {
            if !isFullscreen && webViewIds.count > 1 {
                tabStrip
                    .padding(.bottom, DS.Spacing.m)
            }
        }
        .navigationTitle(titleText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    addWebView()
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .onAppear {
            if webViewIds.isEmpty {
                webViewIds = allWebViews.map(\.id)
                focusedId = initialWebView.id
            } else {
                focusedId = initialWebView.id
            }
        }
    }

    private var titleText: String {
        let n = config.name
        if let id = focusedId, let wv = allWebViews.first(where: { $0.id == id }) {
            return "\(n)[\(wv.indexInConfig)]"
        }
        return n
    }

    /// 底部居中浮动胶囊：tab 数字 + "+"，毛玻璃背景，不与内容争抢宽度
    private var tabStrip: some View {
        HStack(spacing: DS.Spacing.s) {
            ForEach(webViewIds, id: \.self) { id in
                if let wv = allWebViews.first(where: { $0.id == id }) {
                    Button {
                        focusedId = id
                    } label: {
                        Text("\(wv.indexInConfig)")
                            .font(DS.Font.caption1.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .background(
                                Circle().fill(id == focusedId ? DS.Color.accent : .clear)
                            )
                            .foregroundStyle(id == focusedId ? Color.white : DS.Color.labelPrimary)
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            closeWebView(id)
                        } label: { Label("Close", systemImage: "xmark") }
                    }
                }
            }
            Button {
                addWebView()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(DS.Color.labelPrimary)
            }
        }
        .padding(.horizontal, DS.Spacing.s)
        .padding(.vertical, DS.Spacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    private func addWebView() {
        let next = (allWebViews.map(\.indexInConfig).max() ?? 0) + 1
        let wv = WebViewState(clientInstanceId: instance.id, indexInConfig: next)
        env.store.upsertWebView(wv)
        webViewIds.append(wv.id)
        focusedId = wv.id
    }

    private func closeWebView(_ id: UUID) {
        webViewIds.removeAll { $0 == id }
        if focusedId == id {
            focusedId = webViewIds.first
        }
        env.store.deleteWebView(id)
    }
}

/// 单 webview pane：navigation bar (back/home/forward/reload/fullscreen/close) + WKWebView
/// isFullscreen = true 时隐藏 navBar，只留加载进度条 + webview
private struct WebViewPane: View {
    let webView: WebViewState
    let instance: ClientInstance
    let config: ClientConfig
    @Binding var isFullscreen: Bool
    let onClose: () -> Void

    @StateObject private var coordinator = WebViewCoordinator()

    private var homeURL: URL? {
        guard instance.localPort > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(instance.localPort)/")
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isFullscreen {
                navBar
            }
            if coordinator.isLoading {
                progressBar
            }
            if let url = homeURL {
                TunneledWebView(url: url, coordinator: coordinator)
            } else {
                ContentUnavailableView(
                    "Tunnel Not Running",
                    systemImage: "wifi.slash",
                    description: Text("Start the client first (Run)")
                )
            }
        }
        .onChange(of: instance.localPort) { _, _ in
            // tunnel 启动后把 webview 重定向到 home
            coordinator.load(homeURL)
        }
        // 全屏模式浮动工具条：back / forward / home / exit，复用 navBar 同一套动作与禁用逻辑
        .overlay(alignment: .topTrailing) {
            if isFullscreen {
                fullscreenToolbar
            }
        }
    }

    /// 加载进度条 — estimatedProgress KVO 驱动，加载结束即消失
    private var progressBar: some View {
        ProgressView(value: coordinator.estimatedProgress)
            .progressViewStyle(.linear)
            .tint(DS.Color.accent)
    }

    private var navBar: some View {
        HStack(spacing: DS.Spacing.m) {
            Text("\(config.name)[\(webView.indexInConfig)]")
                .font(DS.Font.headline)
                .lineLimit(1)
            Spacer()
            Button {
                coordinator.goBack()
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!coordinator.canGoBack)

            Button {
                coordinator.load(homeURL)
            } label: {
                Image(systemName: "house.fill")
            }
            .disabled(homeURL == nil)

            Button {
                coordinator.goForward()
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!coordinator.canGoForward)

            Button {
                coordinator.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }

            Button {
                withAnimation { isFullscreen = true }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }

            Button(role: .destructive) {
                onClose()
            } label: {
                Image(systemName: "xmark")
            }
        }
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, DS.Spacing.s)
        .background(DS.Color.bgSecondary)
    }

    /// 全屏模式下的浮动导航工具条：右上角毛玻璃胶囊，退出并保留 tab / 页面状态
    private var fullscreenToolbar: some View {
        HStack(spacing: DS.Spacing.m) {
            fullscreenToolbarButton("chevron.left", enabled: coordinator.canGoBack) {
                coordinator.goBack()
            }
            fullscreenToolbarButton("chevron.right", enabled: coordinator.canGoForward) {
                coordinator.goForward()
            }
            fullscreenToolbarButton("house.fill", enabled: homeURL != nil) {
                coordinator.load(homeURL)
            }
            fullscreenToolbarButton("arrow.down.right.and.arrow.up.left", enabled: true) {
                withAnimation { isFullscreen = false }
            }
        }
        .padding(.horizontal, DS.Spacing.s)
        .padding(.vertical, DS.Spacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.trailing, DS.Spacing.m)
        .padding(.top, DS.Spacing.s)
    }

    private func fullscreenToolbarButton(
        _ systemImage: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Color.labelPrimary.opacity(enabled ? 1 : 0.3))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
    }
}

/// 把 WKWebView 的 canGoBack/canGoForward/加载进度状态暴露给 SwiftUI
@MainActor
final class WebViewCoordinator: NSObject, ObservableObject {
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var estimatedProgress: Double = 0
    @Published var isLoading = false

    weak var webView: WKWebView?
    /// 下拉刷新控件 — 加载结束时收起
    fileprivate weak var refreshControl: UIRefreshControl?

    private static let observedKeyPaths = ["canGoBack", "canGoForward", "estimatedProgress", "loading"]

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }
    func load(_ url: URL?) {
        guard let url else { return }
        webView?.load(URLRequest(url: url))
    }

    /// 每个 WKWebView 实例的首次加载只触发一次，避免 updateUIView / 异步重试并发重复加载
    fileprivate func startInitialLoad(_ url: URL, in webView: WKWebView) {
        let key = ObjectIdentifier(webView)
        guard !initialLoadedWebViews.contains(key) else { return }
        initialLoadedWebViews.insert(key)
        webView.load(URLRequest(url: url))
    }
    private var initialLoadedWebViews: Set<ObjectIdentifier> = []

    fileprivate func attach(_ webView: WKWebView) {
        self.webView = webView
        for keyPath in Self.observedKeyPaths {
            webView.addObserver(self, forKeyPath: keyPath, options: .new, context: nil)
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        estimatedProgress = webView.estimatedProgress
        isLoading = webView.isLoading
    }

    fileprivate func detach() {
        guard let wv = webView else { return }
        for keyPath in Self.observedKeyPaths {
            wv.removeObserver(self, forKeyPath: keyPath)
        }
        webView = nil
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        guard let wv = webView else { return }
        switch keyPath {
        case "canGoBack": canGoBack = wv.canGoBack
        case "canGoForward": canGoForward = wv.canGoForward
        case "estimatedProgress": estimatedProgress = wv.estimatedProgress
        case "loading":
            isLoading = wv.isLoading
            if !wv.isLoading { refreshControl?.endRefreshing() }
        default: break
        }
    }

    deinit {
        if let wv = webView {
            for keyPath in Self.observedKeyPaths {
                wv.removeObserver(self, forKeyPath: keyPath)
            }
        }
    }
}

/// WKWebView 包装
private struct TunneledWebView: UIViewRepresentable {
    let url: URL
    @ObservedObject var coordinator: WebViewCoordinator

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.allowsBackForwardNavigationGestures = true
        coordinator.attach(webView)

        // 下拉刷新 — 加载结束由 coordinator 的 loading KVO 收起
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak coordinator] _ in
            coordinator?.reload()
        }, for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        coordinator.refreshControl = refresh
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        // 首次加载延迟到视图挂上 window：挂载前发起 load 会收到页面但不绘制（白屏），
        // reload 时视图已在 window 中所以能画。只在未加载时触发一次。
        guard webView.url == nil else { return }
        if webView.window != nil {
            coordinator.startInitialLoad(url, in: webView)
        } else {
            DispatchQueue.main.async { [weak webView, weak coordinator] in
                guard let webView, let coordinator, webView.url == nil, webView.window != nil else { return }
                coordinator.startInitialLoad(url, in: webView)
            }
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: ()) {
        // 实际清理由 Coordinator.detach 负责
    }
}
