import XCTest
@testable import Qtunnel

@MainActor
final class StoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "tunnel.test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func test_roundtripsAllEntities() {
        let store = Store(defaults: defaults)
        let server = Server(name: "Test", host: "127.0.0.1")
        store.upsertServer(server)
        let cfg = ClientConfig(
            name: "Admin",
            serverId: server.id,
            tunnelPort: 9001,
            cryptoMethod: .aes256cfb,
            secret: "abcdefghijklmnopqrstuvwxyz0123",
            backendHost: "127.0.0.1",
            backendPort: 8080
        )
        store.upsertClientConfig(cfg)
        let inst = ClientInstance(clientConfigId: cfg.id, localPort: 54321)
        store.upsertClientInstance(inst)
        let wv = WebViewState(clientInstanceId: inst.id, indexInConfig: 1, isFocused: true)
        store.upsertWebView(wv)

        // 重新加载
        let reloaded = Store(defaults: defaults)
        XCTAssertEqual(reloaded.data.servers.count, 1)
        XCTAssertEqual(reloaded.data.clientConfigs.count, 1)
        XCTAssertEqual(reloaded.data.clientInstances.count, 1)
        XCTAssertEqual(reloaded.data.webViews.count, 1)
        XCTAssertEqual(reloaded.data.servers[0].name, "Test")
        XCTAssertEqual(reloaded.data.clientConfigs[0].secret, "abcdefghijklmnopqrstuvwxyz0123")
    }

    func test_cascadeDeleteServer() {
        let store = Store(defaults: defaults)
        let server = Server(name: "S", host: "h")
        store.upsertServer(server)
        let cfg = ClientConfig(name: "C", serverId: server.id, tunnelPort: 1, cryptoMethod: .aes256cfb, secret: "x", backendHost: "y", backendPort: 1)
        store.upsertClientConfig(cfg)
        let inst = ClientInstance(clientConfigId: cfg.id)
        store.upsertClientInstance(inst)
        store.upsertWebView(WebViewState(clientInstanceId: inst.id, indexInConfig: 1))

        store.deleteServer(server.id)
        XCTAssertTrue(store.data.servers.isEmpty)
        XCTAssertTrue(store.data.clientConfigs.isEmpty)
        XCTAssertTrue(store.data.clientInstances.isEmpty)
        XCTAssertTrue(store.data.webViews.isEmpty)
    }

    func test_recoversFromCorruptJSON() {
        defaults.set(Data([0, 1, 2, 3]), forKey: Keys.store)
        let store = Store(defaults: defaults)
        XCTAssertTrue(store.data.servers.isEmpty)
    }

    /// 老存档里还有 RC4 配置时，**整份存档必须照样加载成功** ——
    /// 否则 `Store.init` 的 `try?` 兜底会把 servers / configs / instances 一起清空。
    func test_legacyRC4ConfigStillLoadsAndIsFlaggedUnsupported() throws {
        let serverId = UUID()
        let configId = UUID()
        let json = """
        {
          "servers": [
            { "id": "\(serverId.uuidString)", "name": "Old", "host": "10.0.0.1" }
          ],
          "clientConfigs": [
            {
              "id": "\(configId.uuidString)",
              "name": "Legacy",
              "serverId": "\(serverId.uuidString)",
              "tunnelPort": 9000,
              "cryptoMethod": "rc4",
              "secret": "abcdefghij",
              "backendHost": "127.0.0.1",
              "backendPort": 8080
            }
          ],
          "clientInstances": [],
          "webViews": []
        }
        """
        defaults.set(Data(json.utf8), forKey: Keys.store)

        let store = Store(defaults: defaults)
        XCTAssertEqual(store.data.servers.count, 1, "老存档里的 server 不能丢")
        XCTAssertEqual(store.data.clientConfigs.count, 1, "老存档里的 config 不能丢")
        let method = try XCTUnwrap(store.data.clientConfigs.first?.cryptoMethod)
        XCTAssertEqual(method, .rc4Legacy)
        XCTAssertFalse(method.isSupported, "RC4 必须被标记为不支持")
    }

    /// 老配置切换到 AES-256-CFB 时：**只改加密方式**。
    /// 密码、公共端口、私密端口必须原样保留 —— 否则用户复用的服务端就废了。
    func test_upgradeLegacyConfigKeepsSecretAndPorts() {
        let legacy = ClientConfig(
            name: "Legacy",
            serverId: UUID(),
            tunnelPort: 9000,
            cryptoMethod: .rc4Legacy,
            secret: "abcdefghij",
            backendHost: "127.0.0.1",
            backendPort: 8080
        )
        let upgraded = legacy.upgradedToSupportedCrypto()

        XCTAssertEqual(upgraded.cryptoMethod, .aes256cfb)
        XCTAssertTrue(upgraded.cryptoMethod.isSupported)
        XCTAssertEqual(upgraded.secret, legacy.secret, "密码不能变")
        XCTAssertEqual(upgraded.tunnelPort, legacy.tunnelPort, "公共端口不能变")
        XCTAssertEqual(upgraded.backendPort, legacy.backendPort, "私密端口不能变")
        XCTAssertEqual(upgraded.backendHost, legacy.backendHost)
        XCTAssertEqual(upgraded.id, legacy.id)
        XCTAssertEqual(upgraded.serverId, legacy.serverId)
    }

    /// 切换后写进 store 再读出来，算法是 AES、其余字段没丢
    func test_upgradeLegacyConfigPersistsThroughStore() throws {
        let store = Store(defaults: defaults)
        let server = Server(name: "Test", host: "127.0.0.1")
        store.upsertServer(server)
        let legacy = ClientConfig(
            name: "Legacy",
            serverId: server.id,
            tunnelPort: 9000,
            cryptoMethod: .rc4Legacy,
            secret: "abcdefghij",
            backendPort: 8080
        )
        store.upsertClientConfig(legacy)

        let upgraded = legacy.upgradedToSupportedCrypto()
        store.upsertClientConfig(upgraded)

        let saved = try XCTUnwrap(store.data.clientConfigs.first)
        XCTAssertEqual(saved.cryptoMethod, .aes256cfb)
        XCTAssertEqual(saved.secret, "abcdefghij")
        XCTAssertEqual(saved.tunnelPort, 9000)
        XCTAssertEqual(saved.backendPort, 8080)
    }
}
