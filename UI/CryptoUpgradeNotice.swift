import SwiftUI

/// 老配置（RC4）的「可挽救」提示
///
/// - 明说：这个配置现在**不能跑、不能连**（服务端还在用 RC4）
/// - 给出出路：切到 AES-256-CFB
/// - 说明代价：**密码不用换、公共端口 / 私密端口原样复用**
///   （服务端密钥只由 secret 派生，与算法无关；端口也跟算法无关）
/// - 切换只改 `cryptoMethod` 这一个字段
struct CryptoUpgradeNotice: View {
    @Environment(AppEnvironment.self) private var env
    let config: ClientConfig

    @State private var showingConfirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            Label("RC4 is no longer supported — this config can't run or connect yet.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(DS.Font.caption1)
                .foregroundStyle(DS.Color.statusDown)
            Button {
                showingConfirm = true
            } label: {
                Label("Switch to AES-256-CFB", systemImage: "arrow.triangle.2.circlepath")
            }
            .foregroundStyle(DS.Color.accent)
        }
        .alert("RC4 is no longer supported", isPresented: $showingConfirm) {
            Button("Switch to AES-256-CFB") {
                env.upgradeCrypto(for: config)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(CryptoMethod.salvageMessage(tunnelPort: config.tunnelPort,
                                             backendPort: config.backendPort))
        }
    }
}
