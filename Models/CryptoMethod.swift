import Foundation

/// tunnel 加密方法
///
/// ⚠️ RC4 已从客户端移除。`qtunnel-server` 侧仍可能以 `-crypto=rc4` 运行，
/// 这种服务端本 App 无法再与之通信 —— 遇到时必须提示「RC4 已不再支持」。
///
/// `rc4Legacy` 仅为**识别历史存档**而保留（rawValue 仍是 "rc4"）：直接删掉这个
/// case 会让老存档里的 `"cryptoMethod": "rc4"` 解码失败，`Storage/Store.swift`
/// 的 `try?` 兜底会把 servers / configs / instances 一起清空。
/// 任何使用点都必须先查 `isSupported`，否则一律拒绝。
enum CryptoMethod: String, Codable, CaseIterable, Sendable {
    case aes256cfb
    /// 已移除的算法：仅用于识别历史数据，不可用于加密
    case rc4Legacy = "rc4"

    // MARK: - 支持集合

    /// 客户端当前真正支持的加密方式（UI 选择 / 生成命令 / 导入校验都用它）
    static let supported: [CryptoMethod] = [.aes256cfb]

    var isSupported: Bool { Self.supported.contains(self) }

    // MARK: - 展示 / 协议

    /// tunnel-server `-crypto` 参数
    var cliValue: String { rawValue }

    /// 加密 key 字节长度
    var keySize: Int {
        switch self {
        case .aes256cfb: return 32
        case .rc4Legacy: return 16
        }
    }

    /// 用户可见的展示名
    var displayName: String {
        switch self {
        case .aes256cfb: return "AES-256-CFB"
        case .rc4Legacy: return "RC4 (unsupported)"
        }
    }

    /// 生成服务端启动命令用的算法值。
    /// 老配置（RC4）统一换成当前支持的算法 —— 用户复制过去就能直接重启服务端。
    var serverCmdValue: String {
        isSupported ? cliValue : CryptoMethod.supported[0].cliValue
    }

    /// 老配置切换后的目标算法（当前唯一支持的 AES-256-CFB）
    static var upgradeTarget: CryptoMethod { supported[0] }

    // MARK: - 用户提示（文案单一来源）

    /// 服务端仍在用已移除的算法时（导入服务端配置的路径）
    static let serverUnsupportedMessage =
        "RC4 is no longer supported. This tunnel-server is still using RC4 — restart it with -crypto=aes256cfb (keep the same password), then import again."

    /// 本地配置还在用已移除的算法时（打开 / 启动老配置的路径）
    static let configUnsupportedMessage =
        "RC4 is no longer supported. Switch this config to AES-256-CFB, and restart the tunnel-server with -crypto=aes256cfb."

    /// 老配置「可挽救」的完整说明 —— 强调密码与端口都不用换。
    /// 密钥只由 secret 派生（服务端 `secretToKey`），换算法不换 secret，
    /// 所以同一个服务端的公共端口 / 私密端口可以原样复用。
    static func salvageMessage(tunnelPort: Int, backendPort: Int) -> String {
        """
        RC4 is no longer supported, so this config can't run or connect yet. \
        Switch it to AES-256-CFB, then restart the tunnel-server with -crypto=aes256cfb. \
        Your password stays the same and both ports are reused: public :\(tunnelPort), private :\(backendPort).
        """
    }
}
