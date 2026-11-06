import SwiftUI

/// P3 — 隶属于某 server 的 clientConfig 列表
struct ClientConfigListView: View {
    @Environment(AppEnvironment.self) private var env
    let server: Server
    /// 打开某个 config 的实例列表（老配置切换算法后直接跳进去）
    var onOpenConfig: (UUID) -> Void = { _ in }

    @State private var showingAdd = false
    /// 正在编辑的既有 config —— 老配置（RC4）要靠这里提示用户切换算法
    @State private var editingConfig: ClientConfig?
    /// 点到还在用已移除算法（RC4）的 config —— 弹窗问要不要就地切到 AES-256-CFB
    @State private var legacyConfig: ClientConfig?

    private var configs: [ClientConfig] {
        env.store.data.clientConfigs.filter { $0.serverId == server.id }
    }

    var body: some View {
        List {
            if configs.isEmpty {
                ContentUnavailableView(
                    "No Client Configs",
                    systemImage: "list.bullet.rectangle",
                    description: Text("Tap + to add a clientConfig")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(configs) { cfg in
                    if cfg.cryptoMethod.isSupported {
                        NavigationLink(value: NavTarget.config(cfg.id)) {
                            ClientConfigRow(config: cfg, server: server)
                        }
                        .swipeActions {
                            configSwipeActions(for: cfg)
                        }
                    } else {
                        // 还在用已移除算法：不能直接进（跑不起来），先问要不要切算法
                        Button {
                            legacyConfig = cfg
                        } label: {
                            ClientConfigRow(config: cfg, server: server)
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            configSwipeActions(for: cfg)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(server.name)
                        .font(DS.Font.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("ConfigList")
                        .font(DS.Font.caption2)
                        .foregroundStyle(DS.Color.labelSecondary)
                        .lineLimit(1)
                }
            }
        }
        // navigationDestination 已上移到 ServerListView 统一处理
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            ClientConfigEditView(server: server, config: nil)
        }
        .sheet(item: $editingConfig) { cfg in
            ClientConfigEditView(server: server, config: cfg)
        }
        .alert(item: $legacyConfig) { cfg in
            Alert(
                title: Text("RC4 is no longer supported"),
                message: Text(CryptoMethod.salvageMessage(tunnelPort: cfg.tunnelPort,
                                                         backendPort: cfg.backendPort)),
                primaryButton: .default(Text("Switch to AES-256-CFB")) {
                    env.upgradeCrypto(for: cfg)
                    onOpenConfig(cfg.id)
                },
                secondaryButton: .default(Text("Open Instances")) {
                    onOpenConfig(cfg.id)
                }
            )
        }
    }

    @ViewBuilder
    private func configSwipeActions(for cfg: ClientConfig) -> some View {
        Button {
            editingConfig = cfg
        } label: { Label("Edit", systemImage: "pencil") }
        .tint(DS.Color.accent)
        Button(role: .destructive) {
            env.store.deleteClientConfig(cfg.id)
        } label: { Label("Delete", systemImage: "trash") }
    }
}

private struct ClientConfigRow: View {
    let config: ClientConfig
    let server: Server

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(config.name).font(DS.Font.headline)
            HStack(spacing: DS.Spacing.s) {
                Text(config.cryptoMethod.displayName)
                    .font(DS.Font.caption1)
                    .foregroundStyle(config.cryptoMethod.isSupported ? DS.Color.accent : DS.Color.statusDown)
                Text("•").foregroundStyle(DS.Color.labelSecondary)
                Text("\(server.host):\(config.tunnelPort) → :\(config.backendPort)")
                    .font(DS.Font.caption1).foregroundStyle(DS.Color.labelSecondary)
            }
            if !config.cryptoMethod.isSupported {
                Text("Can't run — tap to switch to AES-256-CFB")
                    .font(DS.Font.caption2)
                    .foregroundStyle(DS.Color.statusDown)
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }
}
