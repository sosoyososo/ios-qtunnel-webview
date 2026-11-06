import Foundation

/// 服务端配置反向导入 — 从「已在运行的 tunnel-server」的配置文本还原 ClientConfig
///
/// 支持两种来源（自动识别）：
/// 1. 启动命令：`qtunnel -listen=:9000 -backend=127.0.0.1:8080 -crypto=aes256cfb -secret=xxx`
/// 2. Debian 包 env 文件（`/etc/default/qtunnel`）：
///    ```
///    LISTEN=":9000"
///    BACKEND="127.0.0.1:8080"
///    SECRET=xxx
///    ```
///
/// ⚠️ 命令里的 host 是空的（服务端在本机监听），所以 host 仍需用户指定；
/// 本 parser 只还原端口 / 加密方式 / secret。
///
/// ⚠️ RC4 已从客户端移除：服务端用 `-crypto=rc4`（或不写 `-crypto`，服务端默认值
/// 就是 rc4）时，这里抛 `ParseError.cryptoNoLongerSupported`，提示用户改用 AES-256-CFB。
enum ServerCommandParser {

    /// 解析结果 → 直接映射到 ClientConfig 的字段
    struct Parsed: Hashable, Sendable {
        let listenPort: Int      // → ClientConfig.tunnelPort
        let backendPort: Int     // → ClientConfig.backendPort
        let cryptoMethod: CryptoMethod
        let secret: String       // → ClientConfig.secret（明文）
    }

    enum ParseError: Error, LocalizedError, Equatable {
        case emptyInput
        case noRecognizedFlags
        case missingSecret
        case invalidPort(flag: String, value: String)
        case invalidCryptoMethod(String)
        /// 服务端仍在用已从客户端移除的算法（目前只有 RC4）
        case cryptoNoLongerSupported(reason: String)

        var errorDescription: String? {
            switch self {
            case .emptyInput:
                return "Clipboard is empty"
            case .noRecognizedFlags:
                return "No tunnel-server flags found (expected -listen / -backend / -secret)"
            case .missingSecret:
                return "Missing -secret"
            case .invalidPort(let flag, let value):
                return "Invalid port in \(flag): \(value)"
            case .invalidCryptoMethod(let value):
                return "Unknown crypto method: \(value)"
            case .cryptoNoLongerSupported(let reason):
                return "RC4 is no longer supported. \(reason) Restart it with -crypto=aes256cfb, then import again."
            }
        }
    }

    // MARK: - tunnel-server 的默认值（与 qtunnel-server/src/main.go 一致）
    // 缺少对应 flag 时按服务端的真实默认行为补齐
    // ⚠️ 服务端的 `-crypto` 默认值就是 rc4，而 RC4 已从客户端移除 ——
    //    所以「没写 -crypto」= 服务端在用 RC4，必须报错而不是默默填一个值。

    private static let defaultListen = ":9001"
    private static let defaultBackend = "127.0.0.1:6400"

    /// 取值的 flag（`-flag value` 形式需要吃掉下一个 token）
    private static let valueFlags: Set<String> = ["listen", "backend", "crypto", "secret", "logto"]
    /// 识别但不参与还原的 flag
    private static let knownFlags: Set<String> = ["listen", "backend", "crypto", "secret", "logto", "clientmode"]

    // MARK: - 入口

    /// 自动识别命令 / env 文件并解析
    static func parse(_ text: String) throws -> Parsed {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ParseError.emptyInput }

        let commandFlags = flags(fromCommand: trimmed)
        if !commandFlags.isEmpty {
            return try build(from: commandFlags)
        }
        let envFlags = flags(fromEnvFile: trimmed)
        if !envFlags.isEmpty {
            return try build(from: envFlags)
        }
        throw ParseError.noRecognizedFlags
    }

    // MARK: - 组装

    private static func build(from values: [String: String]) throws -> Parsed {
        guard let secret = values["secret"], !secret.isEmpty else {
            throw ParseError.missingSecret
        }
        let listenValue = values["listen"] ?? defaultListen
        let backendValue = values["backend"] ?? defaultBackend

        let listenPort = try port(from: listenValue, flag: "listen")
        let backendPort = try port(from: backendValue, flag: "backend")

        // crypto：服务端没写 -crypto 时用的是它自己的默认值 —— 目前就是 RC4，
        // 而 RC4 已从客户端移除，所以这里直接报错让用户改服务端。
        guard let cryptoValue = values["crypto"] else {
            throw ParseError.cryptoNoLongerSupported(
                reason: "This command has no -crypto flag, and the server's default is RC4."
            )
        }
        guard let crypto = CryptoMethod.supported.first(where: { $0.cliValue == cryptoValue }) else {
            if cryptoValue == CryptoMethod.rc4Legacy.cliValue {
                throw ParseError.cryptoNoLongerSupported(reason: "This tunnel-server is still using RC4.")
            }
            throw ParseError.invalidCryptoMethod(cryptoValue)
        }
        return Parsed(
            listenPort: listenPort,
            backendPort: backendPort,
            cryptoMethod: crypto,
            secret: secret
        )
    }

    /// 从 `host:port` / `:port` / `port` 里取端口
    private static func port(from value: String, flag: String) throws -> Int {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            throw ParseError.invalidPort(flag: flag, value: value)
        }
        let portString: String
        if let colon = trimmed.lastIndex(of: ":") {
            portString = String(trimmed[trimmed.index(after: colon)...])
        } else {
            portString = trimmed
        }
        guard let port = Int(portString), port > 0, port < 65536 else {
            throw ParseError.invalidPort(flag: flag, value: value)
        }
        return port
    }

    // MARK: - 命令解析

    /// 从命令行 token 里抽取已知 flag
    private static func flags(fromCommand text: String) -> [String: String] {
        let tokens = tokenize(text)
        var values: [String: String] = [:]
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            guard token.hasPrefix("-"), token.count > 1 else {
                i += 1
                continue
            }
            var body = token.dropFirst()
            if body.hasPrefix("-") { body = body.dropFirst() }

            // `-flag=value`
            if let eq = body.firstIndex(of: "=") {
                let key = String(body[body.startIndex..<eq])
                let value = String(body[body.index(after: eq)...])
                if knownFlags.contains(key) { values[key] = value }
                i += 1
                continue
            }

            let key = String(body)
            if !knownFlags.contains(key) {
                i += 1
                continue
            }
            if valueFlags.contains(key) {
                // `-flag value` 形式：吃掉下一个非 flag token
                if i + 1 < tokens.count, !tokens[i + 1].hasPrefix("-") {
                    values[key] = tokens[i + 1]
                    i += 2
                    continue
                }
                i += 1
                continue
            }
            // 布尔 flag（如 -clientmode）
            values[key] = "true"
            i += 1
        }
        return values
    }

    /// 极简 shell 分词：支持引号、转义、`\` 续行
    private static func tokenize(_ input: String) -> [String] {
        let chars = Array(input)
        var tokens: [String] = []
        var current = ""
        var hasToken = false
        var i = 0

        func flush() {
            if hasToken {
                tokens.append(current)
                current = ""
                hasToken = false
            }
        }

        while i < chars.count {
            switch chars[i] {
            case " ", "\t", "\n", "\r":
                flush()
                i += 1
            case "\\":
                guard i + 1 < chars.count else {
                    i += 1
                    continue
                }
                if chars[i + 1] == "\n" {
                    // 续行：当作分隔符
                    flush()
                    i += 2
                } else {
                    current.append(chars[i + 1])
                    hasToken = true
                    i += 2
                }
            case "'":
                i += 1
                while i < chars.count, chars[i] != "'" {
                    current.append(chars[i])
                    hasToken = true
                    i += 1
                }
                if i < chars.count { i += 1 }
            case "\"":
                i += 1
                while i < chars.count, chars[i] != "\"" {
                    if chars[i] == "\\", i + 1 < chars.count {
                        current.append(chars[i + 1])
                        hasToken = true
                        i += 2
                        continue
                    }
                    current.append(chars[i])
                    hasToken = true
                    i += 1
                }
                if i < chars.count { i += 1 }
            default:
                current.append(chars[i])
                hasToken = true
                i += 1
            }
        }
        flush()
        return tokens
    }

    // MARK: - env 文件解析

    /// 从 `KEY=VALUE` 形式的 env 文件里抽取已知 flag
    private static func flags(fromEnvFile text: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[line.startIndex..<eq])
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            var value = String(line[line.index(after: eq)...])
                .trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
               (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            switch key {
            case "listen":   values["listen"] = value
            case "backend":  values["backend"] = value
            case "crypto":   values["crypto"] = value
            case "secret":   values["secret"] = value
            default: break
            }
        }
        return values
    }
}
