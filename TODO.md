# TODO — qtunnel

项目级需求清单。位置固定,每次会话以本文件为准。

---

## [done] Instance 详情页改造

> 涉及模块:`qtunnel-ios-web` (iOS / Swift)

**目标**:Instance 详情页需要补充两块信息/能力。

- [x] **显示加密方法**
  - 当前 Instance 详情页缺少加密方式(cipher)的展示
  - 需要在该页面以可读形式呈现当前 Instance 所属 ClientConfig 的加密方法(如 `rc4` / `aes-256-cfb`)
  - 视觉样式与 `design-system/` 现有 tokens 保持一致
- [x] **新增「拷贝服务端命令」按钮**
  - 在 Instance 详情页添加一个按钮,点击后把对应的服务端启动命令拷贝到剪贴板
  - 命令字符串复用现有逻辑,与配置创建页面保持完全一致
  - 拷贝成功需要 toast/反馈提示

实现:`UI/InstanceDetailView.swift` 新增 `Section("Config")`(在 Run/Stop 之后、WebViews 之前),含 `LabeledRow("Crypto", value: config.cryptoMethod.displayName)` + 一个 inline 按钮,沿用 `copyLocalAddress()` 的 `UIPasteboard` + 2s 状态翻转 + `UIImpactFeedbackGenerator` 反馈模式。`copyServerCmd()` 通过 `ServerCmd.build` 用与 `ClientConfigEditView.generatedCmd()` 同样的入参(包含硬编码 `backendHost = "127.0.0.1"`、`crypto = cliValue`)。Build 验证:`xcodebuild -destination 'iPhone 16 Pro (18.0)'` → BUILD SUCCEEDED。

---

## 信息源(实现时查阅)

- 服务端命令拼装逻辑 → `qtunnel-ios-web/Util/ServerCmd.swift`
- 加密方法枚举/字段 → `qtunnel-ios-web/Models/CryptoMethod.swift`、`Models/ClientConfig.swift`
- 配置创建页面 UI 参考 → `qtunnel-ios-web/UI/ClientConfigEditView.swift`(这里选了加密方法,命令里也会有)

---

## [done] Instance 导入 / 导出

> 涉及模块:`qtunnel-ios-web` (iOS / Swift)

### 目标
- 把一个 Instance 的完整配置(其绑定的 Server + Config)导出为可移植文本,供他人复制粘贴导入
- 在首页提供「导入」按钮,从剪贴板读取 JSON,校验后一键重建 Instance(自动创建 Server / Config 并绑定)

### 数据格式(采用 JSON, schema v2)

```json
{
  "schema_version": 2,
  "kind": "qtunnel.instance.export",
  "exported_at": "2026-09-11T10:49:00Z",
  "instance": {
    "config_name": "my-config",
    "server": {
      "name": "my-server",
      "host": "1.2.3.4"
    },
    "server_port": 9000,
    "backend_port": 8080,
    "crypto_method": "aes256cfb",
    "password": "your-password"
  }
}
```

字段说明:
- `schema_version` — 整数,版本号,用于将来字段演进时兼容性(当前 v2)
- `kind` — 固定字符串 `qtunnel.instance.export`,import 时作为快速识别
- `exported_at` — ISO8601 时间戳,仅供溯源,import 时不强制校验
- `instance.config_name` — Config 的显示名(对应 ClientConfig.name)。**v1 不带此字段**,import 时用 `host:serverPort` 推导回填
- `instance.server.name` — Server 的显示名
- `instance.server.host` — Server 的 host 或 IP(**去重键**)
- `instance.server_port` — 服务端监听端口(对应 Config.qtunnelPort)
- `instance.backend_port` — 后端服务端口(对应 Config.backendPort)
- `instance.crypto_method` — 加密方法,如 `rc4` / `aes256cfb`
- `instance.password` — 密码,明文

> **Schema 演进**:v1 → v2 新增 `instance.config_name`(原来决定"不导出 instance.name"已被反转,因为 ClientConfig 有 name 字段,跨设备保留它更合理)。v1 payload 仍然接受,导入时用 `<host>:<serverPort>` 推导。

### 导入流程
1. 首页新增「导入」按钮
2. 点击 → 从剪贴板读取文本
3. 校验 JSON 格式与字段完整 → 不通过则提示校验失败
4. 去重:
   - **Server 去重**:`server.host`(host 或 IP)匹配 → 不重建,复用现有
   - **Config 去重**:`server.host` **且** `server_port` 都匹配 → 视为重复配置
     - 命中重复 → 弹窗告知「该配置已存在」,弹窗上提供按钮跳转至对应 Config 详情页(无需新建)
     - 不命中 → 创建 Server(若需要) + Config,自动绑定到新 Instance
5. **Backend Service 端口不参与 Config 去重判断**
6. 导入完成 / 命中重复,无论哪种 → **server / config / instance 列表必须刷新**(同一 Store 的 observable 触发 SwiftUI 重渲即可,无需广播)

### 导出流程
1. 在 Instance 详情页提供「导出」按钮
2. 点击 → **先弹一个风险提示**「内容含明文密码,请勿分享给他人」→ 用户确认后,才把 schema 序列化为 JSON 字符串写入剪贴板,并给成功 tip
3. 写入完成后给一条简短 tip「Exported — 含明文密码,请勿分享」

### 已决定的产品规则
- **导出含 `config_name`** — v2 schema 新增,导入时直接用于 ClientConfig.name;v1 payload 回填 `<host>:<serverPort>`
- **导出强制前置风险提示** — 提示文案包含「明文密码」「请勿分享」;用户必须确认才执行复制
- **导入反馈两种结果**:`success` 或 `duplicate`;两种都必须刷新 server / config / instance 列表

实现:
- 新文件 `qtunnel-ios-web/Util/InstanceExport.swift`:schema v2,`Payload`/`ServerRef`/`Instance` Codable 结构(snake_case keys 直接对齐 schema;`config_name` 在 v2 必填、v1 缺失);`encode(instance:config:server:)` 产 pretty + sorted-keys JSON;`decode(_:)` 走 `JSONDecoder` + 业务字段二次校验,产出强类型 `Parsed`(含 `configName`);`ImportError` 枚举含 8 种情况,每条都有 user-facing 文案。v1 → v2 migration:导入 v1 时用 `<host>:<serverPort>` 作为 Config 名,跟 server.name 区分。
- `UI/InstanceDetailView.swift`:新增 `Section("Share")`(在 WebViews 之后),含一个 `square.and.arrow.up` Export 按钮 → `.alert("Export contains plaintext password")` 风险提示(只有 "Copy Anyway" 才执行复制)→ 走 `InstanceExport.encode` + `UIPasteboard` + 2s 状态翻转 + haptic 反馈。
- `UI/ServerListView.swift`:工具栏 `topBarTrailing` 把导入按钮和 `+` 按钮并排(`[↓] [+]`);`attemptImport()` 读剪贴板 → `InstanceExport.decode` → Server dedup(按 host;不命中就创建并 `env.registerServer` 启 probe)→ Config dedup(按 `(serverId, qtunnelPort)`)→ 命中重复给 `Alert` 提供 "View Config" 跳转 `NavTarget.config(id)` → 不命中就创建 `ClientConfig`(`backendHost` 固定 `127.0.0.1`,`name` 用 `parsed.configName`)+ `env.createInstance(for:)` → success alert。列表刷新走 `@Observable` 自动。
- Build 验证:`xcodebuild -destination 'iPhone 16 Pro (18.0)'` → BUILD SUCCEEDED;同步 `xcrun devicectl device install app` 到 iPad (2)(personal team 8V95JS2XCZ)。
- Real-device signing 注意点:`project.yml` 必须写 `DEVELOPMENT_TEAM: 8V95JS2XCZ`(personal team),否则只 `Sign to Run Locally` 在真机会报 `requires a development team`。

---

## [done] 服务端配置反向导入

> 涉及模块:`qtunnel-ios-web` (iOS / Swift)

### 目标
- 原有链路是**单向生成**:`ClientConfigEditView` → `ServerCmd.build()` → 粘到服务端跑
- 新增**反向导入**:服务端已经在跑了,把它的配置文本复制过来,App 自动还原出对应的客户端配置

### 支持的输入格式(自动识别)

1. **启动命令**
   ```
   qtunnel -listen=:9000 \
     -backend=127.0.0.1:8080 \
     -crypto=rc4 \
     -secret=abcdefghij
   ```
   兼容 `-flag=value` / `-flag value` / `--flag` / 引号 / `\` 续行
2. **Debian env 文件**(`/etc/default/qtunnel`)
   ```
   LISTEN=":9000"
   BACKEND="127.0.0.1:8080"
   SECRET=abcdefghij
   ```

### 已决定的产品规则
- **缺失的 flag 按服务端真实默认值补齐** — 与 `qtunnel-server/src/main.go` 保持一致:`listen=:9001` / `backend=127.0.0.1:6400` / `crypto=rc4`
- **`-secret` 缺失直接报错** — 不静默回落到服务端的默认 `secret`(那等于放一个能猜的密码)
- **导入入口放在 `ClientConfigEditView`** — 命令里**不含 host**(服务端在本机监听),host 由所属 `Server` 决定;放在 Config 层就不用再问用户要 host
- **host 不参与还原** — parser 只还原端口 / 加密方式 / secret

实现:
- 新文件 `qtunnel-ios-web/Util/ServerCommandParser.swift`:纯函数 `parse(_:) -> Parsed`,内部按「先试命令行 → 再试 env 文件」自动分流;`Parsed` 含 `listenPort` / `backendPort` / `cryptoMethod` / `secret`;`ParseError` 5 种(`emptyInput` / `noRecognizedFlags` / `missingSecret` / `invalidPort` / `invalidCryptoMethod`),每条都有 user-facing 文案。含手写 shell 分词器(`tokenize`),支持引号、转义、`\` 续行。
- `UI/ClientConfigEditView.swift`:action 区新增 **Import Server Cmd** 按钮(排在 "Generate Server Cmd" 之前)→ `importServerCmd()` 读 `UIPasteboard.general.string` → 解析 → 回填 4 个字段。
- ⚠️ 原文件上挂了两个 `.alert` modifier(SwiftUI 会互相顶掉,后挂的覆盖前面的),统一合并成单个 `.alert(item: $editAlert)`,用 `EditAlert` 枚举区分 `regenerateSecret` / `importSucceeded` / `importFailed(String)`。
- 新文件 `qtunnel-ios-web/Tests/ServerCommandParserTests.swift`:15 个用例,含 **round-trip** —— App 自己 `ServerCmd.build()` 产出的命令必须能被自己解析回来。

验证:
- `xcodebuild test` → 42 tests, 1 skipped, 0 failures(`ServerCommandParserTests` 15/15)
- 模拟器全流程(iPhone 17 Pro):粘贴 `qtunnel -listen=:9000 -backend=127.0.0.1:8080 -crypto=rc4 -secret=abcdefghij` → Import → Public Port `9000` / Private Port `8080` / Method `rc4` / secret `abcdefghij`(替换掉原随机值)全部还原 → Save → 列表行显示 `rc4 • localhost:9,000 -> :8,080`,UserDefaults `tunnel.store.v1` 落盘内容一致

### 已知缺口(未做)
- **`-listen` 的 host 部分被丢弃** — `qtunnel-server/src/main.go:30` 的 `-listen` 是完整 `host:port`,所以 `-listen=203.0.113.5:9000` 里的 host 是可还原的;当前 parser 只取 `:` 后面的端口
- **未验证「导入的配置真能连上」** — 目前只验证到字段还原 + 落库,端到端连通性(真起 `qtunnel-server` + 模拟器客户端)还没做

---

## [done] Makefile 构建 / TestFlight 管线

> 涉及模块:`qtunnel-ios-web` (iOS / Swift)

### 目标
- 参考兄弟项目 `~/Downloads/upwork/drasif/DrAsif/Makefile`,给本项目配一套等价的 Makefile
- 支持:构建、跑模拟器、跑真机、跑单测、archive + 导出 IPA、上传 TestFlight(`make tf`)

### ⚠️ 账号隔离(硬约束)

两个项目用**不同的开发者团队**,ASC key 不可互换:

| 项目 | 团队 | Team ID | 主体 |
|---|---|---|---|
| **qtunnel-ios-web** | Hongtao Wang (Individual) | `25FH23Q3GA` | 本项目 |
| drasif | KANJU LTD | `3C48ZZ4ZCW` | 兄弟项目 |

本地 `~/.private_keys/` 下的两个 key(`9346UK6VDD` / `7R9ND6QVJM`)**都属于 KANJU LTD**,qtunnel 侧还没有 key。

防串号机制:`make asc-check` 在上传前用 `xcrun altool --list-apps` 拉一遍该 key 可见的 App 列表,若看不到 `info.karsa.ios.app.qtunnel` 就直接失败并打印可见列表。误用 drasif 的 key 会在上传前被拦住。

### 目标列表

| 目标 | 作用 |
|---|---|
| `make help` | 列出所有目标 |
| `make project` | `xcodegen generate`(改完 `project.yml` 必跑) |
| `make ios-list` | 列出可用 destination |
| `make ios-sim` | 模拟器构建 + 安装 + 启动 |
| `make ios-device` | 真机(iPhone Air)构建 + 安装 + 启动 |
| `make ios-test` | 单测(`SIM=1` 模拟器 / `DEVICE=1` 真机) |
| `make ios-ipa` | archive + export → `build/ios/export/Qtunnel.ipa` |
| `make ios-tf` | 上传 IPA 到 TestFlight(先跑 `asc-check`) |
| `make asc-check` | 校验 ASC key 属于本 App 的团队 |
| `make clean` | 清 build 产物 |

### 实现
- 新文件 `qtunnel-ios-web/Makefile`:原生 SwiftUI 工程(无 `npx cap`),`DEVELOPMENT_TEAM=25FH23Q3GA`
- 新文件 `qtunnel-ios-web/exportOptions-appstore.plist`:`method=app-store-connect` / `teamID=25FH23Q3GA` / `signingStyle=automatic`
- 新文件 `qtunnel-ios-web/Makefile.local.example` → 复制成 `Makefile.local`(已 gitignore)填 ASC 凭证
- `project.yml`:Qtunnel target 加 `MARKETING_VERSION=0.1.0` / `CURRENT_PROJECT_VERSION=1`;`info.properties` 里 `CFBundleShortVersionString` / `CFBundleVersion` 改成 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` —— 否则 `make ios-ipa IOS_VERSION=0.2.0 IOS_BUILD=7` 改不动版本号
- `make ios-ipa` / `make ios-tf` 都带 `-allowProvisioningUpdates`,Xcode 首次运行会自动签发 Apple Distribution 证书和 App Store 描述文件

### 验证
- `make ios-sim` → BUILD SUCCEEDED + 模拟器启动成功(pid 60474)
- `make ios-device` → 真机构建 + 安装成功;启动因**手机锁屏**被拒 → Makefile 对 `Locked` 单独降级为警告(提示手动打开),其它错误仍然 fail
- `make ios-test` → 42 tests, 1 skipped, 0 failures,**TEST SUCCEEDED**
- `make ios-ipa` → ARCHIVE SUCCEEDED + EXPORT SUCCEEDED,IPA 2.4M;解包核对:
  - `TeamIdentifier = 25FH23Q3GA` ✅(不是 drasif 的团队)
  - 描述文件 `iOS Team Store Provisioning Profile: com.karsa.qtunnel.app`,有效期到 2027-11-04(当时 bundle id 尚未改名,改名后需重新 archive)
  - 版本 `0.1.0` / build `1`
- `make ios-ipa IOS_VERSION=0.2.0 IOS_BUILD=7` → 导出 IPA 的 `CFBundleShortVersionString=0.2.0` / `CFBundleVersion=7`,覆盖生效
- `make asc-check`(无凭证)→ 打印配置指引后 fail
- `make asc-check ASC_API_KEY_ID=9346UK6VDD ASC_API_ISSUER=bbd022ec-…`(故意用 drasif 的 key)→ **ASC ACCOUNT MISMATCH**,列出该 key 可见的 `com.drasif.app.diet` 后 fail ✅ 防串号生效

### 已知缺口
- **qtunnel 团队的 ASC API key** —— 已就位:凭证放在 `~/.asc/Hongtao_Wang/team_key/`(`key_id` / `issuer_id` / `AuthKey_3Q68WNN5JG.p8`),Makefile 直接从该目录读,**不写进仓库**。altool 只认 `~/.private_keys/`,那里已有一份副本
- **ASC App 记录** —— 已建,`make asc-check` 能看到 `info.karsa.ios.app.qtunnel`
- `make ios-tf` **已实跑成功**:2026-11-04 17:26 上传 Veilink 0.1.0 (build 1) → `UPLOAD SUCCEEDED with no errors`,Delivery UUID `39c041b2-429c-47b8-a6c0-9ccd3b7f1700`;处理完成后应出现在 TestFlight

---

## [done] 改名 Veilink + bundle id 变更

> 涉及模块:`qtunnel-ios-web` (iOS / Swift)

### 改动
- **App 显示名**:`Porta` → **`Veilink`**(`project.yml` 的 `CFBundleDisplayName` + `UI/HelpGuideView.swift` / `UI/ServerListView.swift` 里 5 处 "Porta" 文案)
- **bundle id**:`com.karsa.qtunnel.app` → **`info.karsa.ios.app.qtunnel`**
  - 依据:用户在 Xcode 里直接改的 `Qtunnel.xcodeproj/project.pbxproj`(16:56),但 `project.yml` 没同步,导致 `xcodegen generate` 会把改动覆盖回旧 id —— 现已两边对齐
  - 测试 target 的 bundle id 保持 `com.karsa.qtunnel.app.tests`(跟随用户在 Xcode 里的改动,测试 bundle 跑在宿主 App 进程内,不随包发布)
- `Makefile` 的 `BUNDLE_ID` 同步改成 `info.karsa.ios.app.qtunnel`(`ios-sim` / `ios-device` 启动、`asc-check` 校验都用它)

### 验证
- `make ios-device` → 真机构建 + 安装 + 启动成功;设备上 App 显示为 **`Veilink  info.karsa.ios.app.qtunnel  0.1.0  1`** ✅
- `make ios-test`(模拟器)→ 42 tests, 1 skipped, 0 failures,**TEST SUCCEEDED**
- `make ios-ipa` 需在改名后重跑(之前那个 IPA 还是旧 id + 旧名)

### 已知缺口
- **真机跑单测当前跑不通** —— 与本次改动无关:设备是**无线连接**,runner 启动 ~18 秒后报 `Exiting due to IDE disconnection` / `test runner exited with code 74`。已用「完全回退到旧 bundle id」做过对照实验,同样失败 → 判定为环境问题。**插 USB 线**再跑 `make ios-test DEVICE=1` 应该就正常了

---

## 信息源(实现时查阅)

- 服务端 flag 与默认值 → `qtunnel-server/src/main.go`(flag 定义 + `main.go` 默认值)
- 启动命令拼装 → `qtunnel-ios-web/Util/ServerCmd.swift`
- 反向解析 → `qtunnel-ios-web/Util/ServerCommandParser.swift`
- 导入 UI → `qtunnel-ios-web/UI/ClientConfigEditView.swift`
- 现有 JSON 导入(Instance 级) → `qtunnel-ios-web/Util/InstanceExport.swift` + `UI/ServerListView.swift`
- Makefile 参考模板 → `~/Downloads/upwork/drasif/DrAsif/Makefile`
- 团队 / 账号 → `qtunnel-ios-web/project.yml` 的 `DEVELOPMENT_TEAM`
