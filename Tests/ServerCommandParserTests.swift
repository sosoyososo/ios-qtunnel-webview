import XCTest
@testable import Qtunnel

final class ServerCommandParserTests: XCTestCase {

    // MARK: - 命令

    func test_parsesMultiLineCommandWithBackslashContinuation() throws {
        let cmd = """
        qtunnel -listen=:9000 \\
          -backend=127.0.0.1:8080 \\
          -crypto=aes256cfb \\
          -secret=abcdefghij
        """
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "abcdefghij")
    }

    func test_parsesSingleLineCommand() throws {
        let cmd = "qtunnel -listen=:9000 -backend=127.0.0.1:8080 -crypto=aes256cfb -secret=s3cret"
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "s3cret")
    }

    func test_parsesSpaceSeparatedFlags() throws {
        let cmd = "qtunnel -listen :9001 -backend 127.0.0.1:6400 -crypto aes256cfb -secret abc"
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9001)
        XCTAssertEqual(parsed.backendPort, 6400)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "abc")
    }

    func test_parsesDoubleDashAndExtraFlags() throws {
        let cmd = "/usr/bin/qtunnel --listen=:9000 --backend=127.0.0.1:8080 --crypto=aes256cfb --secret=abc --clientmode --logto=syslog"
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.secret, "abc")
    }

    func test_parsesQuotedValues() throws {
        let cmd = #"qtunnel -listen=":9000" -backend="127.0.0.1:8080" -crypto="aes256cfb" -secret="a b c""#
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.secret, "a b c")
    }

    func test_missingFlagsFallBackToServerDefaults() throws {
        // qtunnel-server/src/main.go 的默认值：listen=:9001 backend=127.0.0.1:6400
        // ⚠️ crypto 的服务端默认值是 rc4，而 RC4 已从客户端移除 → 必须报错
        XCTAssertThrowsError(try ServerCommandParser.parse("qtunnel -secret=abc")) { error in
            guard case .cryptoNoLongerSupported(_) = error as? ServerCommandParser.ParseError else {
                return XCTFail("expected cryptoNoLongerSupported, got \(error)")
            }
        }
    }

    func test_roundTripsCommandGeneratedByApp() throws {
        // App 里「Generate Server Cmd」产出的命令，必须能被自己解析回来
        let cmd = ServerCmd.build(
            listenPort: 9000,
            backendHost: "127.0.0.1",
            backendPort: 8080,
            crypto: "aes256cfb",
            secret: "abcdefghij"
        )
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "abcdefghij")
    }

    // MARK: - 客户端命令

    func test_clientCmdFormatMatchesServerStyle() {
        let cmd = ClientCmd.build(
            listen: "127.0.0.1:61267",
            backendHost: "118.178.231.87",
            backendPort: 13327,
            crypto: "aes256cfb",
            secret: "abcdefghij"
        )
        XCTAssertEqual(
            cmd,
            """
            qtunnel -clientmode=true \\
              -listen=127.0.0.1:61267 \\
              -backend=118.178.231.87:13327 \\
              -crypto=aes256cfb \\
              -secret=abcdefghij
            """
        )
    }

    func test_roundTripsClientCmdGeneratedByApp() throws {
        // App 里「Copy Client Cmd」产出的命令，必须能被自己解析回来
        let cmd = ClientCmd.build(
            listen: "127.0.0.1:61267",
            backendHost: "118.178.231.87",
            backendPort: 13327,
            crypto: "aes256cfb",
            secret: "abcdefghij"
        )
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 61267)
        XCTAssertEqual(parsed.backendPort, 13327)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "abcdefghij")
    }

    // MARK: - env 文件

    func test_parsesDebianEnvFile() throws {
        let env = """
        CLIENT_MODE=false
        LISTEN=":6400"
        BACKEND="127.0.0.1:3128"
        CRYPTO="aes256cfb"
        SECRET=secret
        LOGTO=syslog
        """
        let parsed = try ServerCommandParser.parse(env)
        XCTAssertEqual(parsed.listenPort, 6400)
        XCTAssertEqual(parsed.backendPort, 3128)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "secret")
    }

    func test_parsesEnvFileWithCommentsAndUnquotedValues() throws {
        let env = """
        # tunnel server config
        LISTEN=:9000
        BACKEND=127.0.0.1:8080
        CRYPTO=aes256cfb
        SECRET=abc
        """
        let parsed = try ServerCommandParser.parse(env)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.cryptoMethod, .aes256cfb)
        XCTAssertEqual(parsed.secret, "abc")
    }

    // MARK: - 错误

    func test_emptyInputThrows() {
        XCTAssertThrowsError(try ServerCommandParser.parse("   \n  ")) { error in
            XCTAssertEqual(error as? ServerCommandParser.ParseError, .emptyInput)
        }
    }

    func test_unrecognizedTextThrows() {
        XCTAssertThrowsError(try ServerCommandParser.parse("hello world")) { error in
            XCTAssertEqual(error as? ServerCommandParser.ParseError, .noRecognizedFlags)
        }
    }

    func test_missingSecretThrows() {
        XCTAssertThrowsError(try ServerCommandParser.parse("qtunnel -listen=:9000 -crypto=aes256cfb")) { error in
            XCTAssertEqual(error as? ServerCommandParser.ParseError, .missingSecret)
        }
    }

    func test_invalidPortThrows() {
        XCTAssertThrowsError(try ServerCommandParser.parse("qtunnel -listen=:abc -secret=x")) { error in
            XCTAssertEqual(error as? ServerCommandParser.ParseError, .invalidPort(flag: "listen", value: ":abc"))
        }
    }

    func test_outOfRangePortThrows() {
        XCTAssertThrowsError(try ServerCommandParser.parse("qtunnel -listen=:70000 -secret=x")) { error in
            XCTAssertEqual(error as? ServerCommandParser.ParseError, .invalidPort(flag: "listen", value: ":70000"))
        }
    }

    func test_unknownCryptoThrows() {
        XCTAssertThrowsError(try ServerCommandParser.parse("qtunnel -crypto=des -secret=x")) { error in
            XCTAssertEqual(error as? ServerCommandParser.ParseError, .invalidCryptoMethod("des"))
        }
    }

    // MARK: - RC4 已移除

    func test_explicitRC4IsRejectedWithUnsupportedMessage() {
        XCTAssertThrowsError(
            try ServerCommandParser.parse("qtunnel -listen=:9000 -crypto=rc4 -secret=x")
        ) { error in
            guard case .cryptoNoLongerSupported(_) = error as? ServerCommandParser.ParseError else {
                return XCTFail("expected cryptoNoLongerSupported, got \(error)")
            }
            let message = (error as? ServerCommandParser.ParseError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("RC4 is no longer supported"), message)
            XCTAssertTrue(message.contains("-crypto=aes256cfb"), message)
        }
    }

    func test_missingCryptoFlagIsRejectedAsServerDefaultRC4() {
        XCTAssertThrowsError(
            try ServerCommandParser.parse("qtunnel -listen=:9000 -secret=x")
        ) { error in
            guard case .cryptoNoLongerSupported(_) = error as? ServerCommandParser.ParseError else {
                return XCTFail("expected cryptoNoLongerSupported, got \(error)")
            }
            let message = (error as? ServerCommandParser.ParseError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("no -crypto flag"), message)
        }
    }
}
