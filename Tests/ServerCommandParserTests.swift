import XCTest
@testable import Qtunnel

final class ServerCommandParserTests: XCTestCase {

    // MARK: - 命令

    func test_parsesMultiLineCommandWithBackslashContinuation() throws {
        let cmd = """
        qtunnel -listen=:9000 \\
          -backend=127.0.0.1:8080 \\
          -crypto=rc4 \\
          -secret=abcdefghij
        """
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.cryptoMethod, .rc4)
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
        let cmd = "qtunnel -listen :9001 -backend 127.0.0.1:6400 -secret abc"
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9001)
        XCTAssertEqual(parsed.backendPort, 6400)
        XCTAssertEqual(parsed.cryptoMethod, .rc4)   // 未指定 → 服务端默认
        XCTAssertEqual(parsed.secret, "abc")
    }

    func test_parsesDoubleDashAndExtraFlags() throws {
        let cmd = "/usr/bin/qtunnel --listen=:9000 --backend=127.0.0.1:8080 --secret=abc --clientmode --logto=syslog"
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.secret, "abc")
    }

    func test_parsesQuotedValues() throws {
        let cmd = #"qtunnel -listen=":9000" -backend="127.0.0.1:8080" -secret="a b c""#
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.secret, "a b c")
    }

    func test_missingFlagsFallBackToServerDefaults() throws {
        // qtunnel-server/src/main.go 的默认值：listen=:9001 backend=127.0.0.1:6400 crypto=rc4
        let parsed = try ServerCommandParser.parse("qtunnel -secret=abc")
        XCTAssertEqual(parsed.listenPort, 9001)
        XCTAssertEqual(parsed.backendPort, 6400)
        XCTAssertEqual(parsed.cryptoMethod, .rc4)
    }

    func test_roundTripsCommandGeneratedByApp() throws {
        // App 里「Generate Server Cmd」产出的命令，必须能被自己解析回来
        let cmd = ServerCmd.build(
            listenPort: 9000,
            backendHost: "127.0.0.1",
            backendPort: 8080,
            crypto: "rc4",
            secret: "abcdefghij"
        )
        let parsed = try ServerCommandParser.parse(cmd)
        XCTAssertEqual(parsed.listenPort, 9000)
        XCTAssertEqual(parsed.backendPort, 8080)
        XCTAssertEqual(parsed.cryptoMethod, .rc4)
        XCTAssertEqual(parsed.secret, "abcdefghij")
    }

    // MARK: - env 文件

    func test_parsesDebianEnvFile() throws {
        let env = """
        CLIENT_MODE=false
        LISTEN=":6400"
        BACKEND="127.0.0.1:3128"
        SECRET=secret
        LOGTO=syslog
        """
        let parsed = try ServerCommandParser.parse(env)
        XCTAssertEqual(parsed.listenPort, 6400)
        XCTAssertEqual(parsed.backendPort, 3128)
        XCTAssertEqual(parsed.cryptoMethod, .rc4)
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
        XCTAssertThrowsError(try ServerCommandParser.parse("qtunnel -listen=:9000")) { error in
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
}
