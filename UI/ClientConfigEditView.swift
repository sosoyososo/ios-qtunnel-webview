import SwiftUI

/// P4 — 新增 / 编辑 clientConfig
/// Config = name + tunnelPort(server's listen port) + backendPort + crypto + secret
struct ClientConfigEditView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let server: Server
    let config: ClientConfig?

    @State private var name: String
    @State private var tunnelPortText: String
    @State private var cryptoMethod: CryptoMethod
    @State private var secret: String
    @State private var backendPortText: String
    @State private var nameSuggestion: String
    @State private var showingCmd = false
    @State private var isSaving = false
    @State private var editAlert: EditAlert?

    /// 单一 alert 出口 —— 同一 View 上挂两个 alert modifier 会互相顶掉
    enum EditAlert: Identifiable {
        case regenerateSecret
        case importSucceeded
        case importFailed(String)
        /// 服务端 / 老配置仍在用已被移除的算法（RC4）
        case cryptoUnsupported(String)

        var id: String {
            switch self {
            case .regenerateSecret:     return "regen"
            case .importSucceeded:      return "import-ok"
            case .importFailed(let msg): return "import-err-\(msg)"
            case .cryptoUnsupported(let msg): return "crypto-unsupported-\(msg)"
            }
        }
    }

    init(server: Server, config: ClientConfig?) {
        self.server = server
        self.config = config
        _name = State(initialValue: config?.name ?? "")
        _tunnelPortText = State(initialValue: config.map { String($0.tunnelPort) } ?? "")
        _cryptoMethod = State(initialValue: config?.cryptoMethod ?? .aes256cfb)
        _secret = State(initialValue: config?.secret ?? Password.generate())
        _backendPortText = State(initialValue: config.map { String($0.backendPort) } ?? "")
        _nameSuggestion = State(initialValue: DockerName.suggest())
    }

    /// 打开的是一份还在用 RC4 的老配置（RC4 已从客户端移除）
    private var usesRemovedCrypto: Bool {
        guard let method = config?.cryptoMethod else { return false }
        return !method.isSupported
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Config") {
                    TextField("Name", text: $name, prompt: Text(nameSuggestion))
                        .textInputAutocapitalization(.never)
                }
                Section("Server") {
                    LabeledContent("Host", value: server.host)
                    LabeledContent("Public Port") {
                        TextField("tunnel listens on", text: $tunnelPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Private Port") {
                        TextField("forwards to backend", text: $backendPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Section("Crypto") {
                    if cryptoMethod.isSupported {
                        Picker("Method", selection: $cryptoMethod) {
                            ForEach(CryptoMethod.supported, id: \.self) { m in
                                Text(m.cliValue).tag(m)
                            }
                        }
                    } else {
                        // 老配置还在用已被移除的 RC4 —— 明确告诉用户，并给一个切换入口
                        Label("RC4 is no longer supported", systemImage: "exclamationmark.triangle.fill")
                            .font(DS.Font.caption1)
                            .foregroundStyle(DS.Color.statusDown)
                        Button("Switch to AES-256-CFB") {
                            cryptoMethod = .aes256cfb
                        }
                        .foregroundStyle(DS.Color.accent)
                    }
                    HStack {
                        Text(secret).font(DS.Font.mono).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Regenerate") {
                            editAlert = .regenerateSecret
                        }
                        .foregroundStyle(DS.Color.accent)
                    }
                }
                Section {
                    Button {
                        importServerCmd()
                    } label: {
                        Label("Import Server Cmd", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingCmd = true
                    } label: {
                        Label("Generate Server Cmd", systemImage: "terminal")
                    }
                    .disabled(!isValid)
                }
            }
            .navigationTitle(config == nil ? "New Config" : "Edit Config")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !isSaving else { return }
                        isSaving = true
                        saveConfig()
                        dismiss()
                    }
                    .disabled(!isValid || isSaving)
                }
            }
            .sheet(isPresented: $showingCmd) {
                ServerCmdModal(
                    title: "Server Start Command",
                    command: generatedCmd()
                )
            }
            .alert(item: $editAlert) { alert in
                switch alert {
                case .regenerateSecret:
                    return Alert(
                        title: Text("Regenerate Password?"),
                        message: Text("Old server command will stop working. Copy the new command after saving."),
                        primaryButton: .destructive(Text("Regenerate")) { secret = Password.generate() },
                        secondaryButton: .cancel(Text("Cancel"))
                    )
                case .importSucceeded:
                    return Alert(
                        title: Text("Server Cmd imported"),
                        message: Text("Public port, private port, crypto and password were filled from the clipboard."),
                        dismissButton: .default(Text("OK"))
                    )
                case .importFailed(let msg):
                    return Alert(
                        title: Text("Import failed"),
                        message: Text(msg),
                        dismissButton: .default(Text("OK"))
                    )
                case .cryptoUnsupported(let msg):
                    return Alert(
                        title: Text("RC4 is no longer supported"),
                        message: Text(msg),
                        primaryButton: .default(Text("Switch to AES-256-CFB")) {
                            cryptoMethod = .aes256cfb
                        },
                        secondaryButton: .cancel(Text("Later"))
                    )
                }
            }
            .onAppear {
                // 打开一份还在用 RC4 的老配置 —— 先告诉用户这个算法已经没了
                // 切换只改加密方式：密码 / 公共端口 / 私密端口都保持不变
                if usesRemovedCrypto, let cfg = config {
                    editAlert = .cryptoUnsupported(
                        CryptoMethod.salvageMessage(tunnelPort: cfg.tunnelPort,
                                                   backendPort: cfg.backendPort)
                    )
                }
            }
        }
    }

    private var isValid: Bool {
        !secret.isEmpty
            && (Int(tunnelPortText).map { $0 > 0 && $0 < 65536 } ?? false)
            && (Int(backendPortText).map { $0 > 0 && $0 < 65536 } ?? false)
    }

    /// 从剪贴板读取已在运行的 tunnel-server 配置（启动命令或 /etc/default/qtunnel），
    /// 还原端口 / 加密方式 / secret。host 由所属 Server 决定，命令里不含。
    private func importServerCmd() {
        guard let raw = UIPasteboard.general.string else {
            editAlert = .importFailed("Clipboard is empty")
            return
        }
        do {
            let parsed = try ServerCommandParser.parse(raw)
            tunnelPortText = String(parsed.listenPort)
            backendPortText = String(parsed.backendPort)
            cryptoMethod = parsed.cryptoMethod
            secret = parsed.secret
            editAlert = .importSucceeded
        } catch let error as ServerCommandParser.ParseError {
            if case .cryptoNoLongerSupported = error {
                editAlert = .cryptoUnsupported(error.localizedDescription)
            } else {
                editAlert = .importFailed(error.localizedDescription)
            }
        } catch {
            editAlert = .importFailed(error.localizedDescription)
        }
    }

    private func generatedCmd() -> String {
        let listen = Int(tunnelPortText) ?? 0
        let bePort = Int(backendPortText) ?? 0
        return ServerCmd.build(
            listenPort: listen,
            backendHost: "127.0.0.1",
            backendPort: bePort,
            crypto: cryptoMethod.serverCmdValue,
            secret: secret
        )
    }

    private func saveConfig() {
        guard let qp = Int(tunnelPortText),
              let bp = Int(backendPortText) else { return }
        // Name 留空 → 回退用 placeholder（Docker 风格随机名）
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let finalName = trimmed.isEmpty ? nameSuggestion : trimmed
        let cfg = ClientConfig(
            id: config?.id ?? UUID(),
            name: finalName,
            serverId: server.id,
            tunnelPort: qp,
            cryptoMethod: cryptoMethod,
            secret: secret,
            backendPort: bp
        )
        env.store.upsertClientConfig(cfg)
    }
}

/// Docker 容器名风格的随机双段名：`<形容词>_<科学家>`，仅作 TextField 占位符。
/// 用户键入即覆盖；清空则占位符重新出现。
enum DockerName {
    private static let adjectives = [
        "admiring", "adoring", "affectionate", "blissful", "brave", "clever",
        "compassionate", "confident", "dazzling", "determined", "eager",
        "ecstatic", "elastic", "elated", "elegant", "eloquent", "epic",
        "fervent", "festive", "focused", "furious", "gallant", "goofy",
        "happy", "hopeful", "jovial", "keen", "kind", "loving",
        "modest", "nostalgic", "peaceful", "pensive", "proud", "quirky",
        "recursing", "relaxed", "resolute", "silly", "sleepy", "stoic",
        "stunning", "wonderful", "zen"
    ]

    private static let scientists = [
        "agnesi", "albattani", "archimedes", "aryabhata", "babbage", "bardeen",
        "bartik", "bohr", "brahmagupta", "cannon", "carson", "cerf",
        "chandrasekhar", "chaplygin", "chebyshev", "clarke", "cori", "cray",
        "curie", "darwin", "davinci", "dijkstra", "dirac", "einstein",
        "elion", "engelbart", "euclid", "euler", "faraday", "fermi",
        "feynman", "franklin", "galileo", "galois", "gauss", "germain",
        "goldberg", "hawking", "heisenberg", "herschel", "hodgkin", "hopper",
        "hypatia", "jackson", "jemison", "joliot", "kalam", "kepler",
        "khayyam", "khorana", "knuth", "lamport", "leavitt", "lovelace",
        "maxwell", "mayer", "mccarthy", "mcclintock", "meitner", "mendel",
        "mendeleev", "merkle", "mirzakhani", "morse", "napier", "nash",
        "neumann", "newton", "nightingale", "nobel", "noether", "noyce",
        "panini", "pascal", "pasteur", "perlman", "pike", "poincare",
        "raman", "ramanujan", "ritchie", "robinson", "rosalind", "rubin",
        "sammet", "shamir", "shannon", "shockley", "sutherland", "tesla",
        "thompson", "torvalds", "turing", "varahamihira", "visvesvaraya",
        "volhard", "wiles", "williams", "wolfram", "wozniak", "wright",
        "yalow", "yonath"
    ]

    static func suggest() -> String {
        let adj = adjectives.randomElement() ?? "happy"
        let sci = scientists.randomElement() ?? "curie"
        return "\(adj)_\(sci)"
    }
}
