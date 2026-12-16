import Foundation

/// 拼接 qtunnel 客户端（-clientmode=true）启动命令
/// 与 ServerCmd 同一决策：跨平台可粘贴运行（POSIX 风格 backslash 续行）
enum ClientCmd {

    /// 生成命令字符串
    /// - Parameters:
    ///   - listen: 客户端本地监听地址（host:port，如 127.0.0.1:61267）
    ///   - backendHost: tunnel-server 的 host（VPS 公网地址）
    ///   - backendPort: tunnel-server 监听端口（tunnelPort）
    ///   - crypto: 加密方法（必须与 server 端一致）
    ///   - secret: 密码
    ///   - executable: 可执行文件路径，默认 `qtunnel`
    static func build(
        listen: String,
        backendHost: String,
        backendPort: Int,
        crypto: String,
        secret: String,
        executable: String = "qtunnel"
    ) -> String {
        """
        \(executable) -clientmode=true \\
          -listen=\(listen) \\
          -backend=\(backendHost):\(backendPort) \\
          -crypto=\(crypto) \\
          -secret=\(secret)
        """
    }
}
