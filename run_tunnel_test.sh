#!/bin/bash
# E2E 协议测试 —— 跨语言字节级一致性验证
#
# 用工作区同级的后端参考实现（qtunnel-server, Go）起隧道，
# 再用 iOS 端**真实的** Swift 协议源码（Cipher / KeyDerivation / TunnelConnection）
# 连上去做一次加密 HTTP 往返。
#
# 之所以必须两端都用真实实现：qtunnel 协议对 key 派生有 off-by-one
# （见 qtunnel-server/doc/PROTOCOL.md），Swift 侧只要有一字节对不上，
# 加密流就解不开、连接直接静默失败。
#
# 用法: bash run_tunnel_test.sh
#
# 前置:
#   - Go toolchain      (编译后端参考实现)
#   - python3           (起 file server 当 mock backend)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WORKSPACE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"           # 工作区根：含 qtunnel-ios-web/ 与 qtunnel-server/
SERVER_SRC="$WORKSPACE_DIR/qtunnel-server/src"        # 后端参考实现（同级独立仓库）

SECRET="testsecret"
SERVER_PORT=29001
BACKEND_PORT=28080

TMPDIR_RUN="$(mktemp -d)"
SERVER_PID=""
BACKEND_PID=""

cleanup() {
    # cleanup 里每条命令都必须容错：输出管道（stdout 与 stderr 可能都已被 `| head` 关闭）
    # 一旦写入失败，set -e 会中止 cleanup 自身，后面的 kill 跑不到
    # → 后端服务变成孤儿进程继续占着端口
    echo "[cleanup] 停止服务..." 2>/dev/null || true
    [ -n "$SERVER_PID" ]  && kill "$SERVER_PID"  2>/dev/null || true
    [ -n "$BACKEND_PID" ] && kill "$BACKEND_PID" 2>/dev/null || true
    wait 2>/dev/null || true
    rm -rf "$TMPDIR_RUN" 2>/dev/null || true
    return 0
}
trap cleanup EXIT INT TERM HUP
# 忽略 SIGPIPE：否则输出被管道截断（如 `| head`）时脚本会被信号直接杀死，
# EXIT trap 来不及跑 → 后端服务变成孤儿进程继续占着端口
trap '' PIPE

die() { echo "❌ $*" >&2; exit 1; }

# ---------- 前置检查 ----------

command -v go      >/dev/null || die "缺少 go toolchain"
command -v python3 >/dev/null || die "缺少 python3"
[ -d "$SERVER_SRC" ] || die "找不到后端参考实现: $SERVER_SRC
（期望工作区同级存在 qtunnel-server/，即 $WORKSPACE_DIR/qtunnel-server）"

port_busy() { lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; }
for p in "$SERVER_PORT" "$BACKEND_PORT"; do
    port_busy "$p" && die "端口 $p 已被占用，先释放再跑（lsof -nP -iTCP:$p -sTCP:LISTEN 查看）"
done

# ---------- 1. 编译后端参考实现 ----------

echo "[1/4] 编译后端参考实现 (qtunnel-server)..."
# GOCACHE 指向临时目录：默认的 ~/Library/Caches/go-build 在受限环境下可能不可写
( cd "$SERVER_SRC" && GOCACHE="$TMPDIR_RUN/gocache" GOFLAGS=-mod=mod \
    go build -o "$TMPDIR_RUN/qtunnel-server" . ) \
    || die "编译后端失败"

# ---------- 2. 启动 mock backend ----------

echo "[2/4] 启动 file server on :$BACKEND_PORT (backend)..."
python3 -m http.server "$BACKEND_PORT" --directory "$WORKSPACE_DIR" &>/dev/null &
BACKEND_PID=$!
sleep 1
kill -0 "$BACKEND_PID" 2>/dev/null || die "file server 启动失败"

# ---------- 3. 启动后端 tunnel-server ----------

echo "[3/4] 启动 qtunnel-server on :$SERVER_PORT -> 127.0.0.1:$BACKEND_PORT (crypto=rc4)..."
"$TMPDIR_RUN/qtunnel-server" \
    -listen=:$SERVER_PORT \
    -backend=127.0.0.1:$BACKEND_PORT \
    -crypto=rc4 \
    -secret=$SECRET &>/dev/null &
SERVER_PID=$!
sleep 1
kill -0 "$SERVER_PID" 2>/dev/null || die "qtunnel-server 启动失败"

# ---------- 4. 编译并运行 Swift harness（复用真实协议源码）----------

echo "[4/4] 编译 Swift harness（复用真实 Cipher / KeyDerivation / TunnelConnection 源码）..."
SWIFT_FILES=(
    "$SCRIPT_DIR/Models/CryptoMethod.swift"
    "$SCRIPT_DIR/Protocol/Cipher.swift"
    "$SCRIPT_DIR/Protocol/KeyDerivation.swift"
    "$SCRIPT_DIR/Protocol/RC4Cipher.swift"
    "$SCRIPT_DIR/Protocol/AES256CFBCipher.swift"
    "$SCRIPT_DIR/Util/Log.swift"
    "$SCRIPT_DIR/Protocol/TunnelConnection.swift"
    "$SCRIPT_DIR/test_tunnel_harness.swift"
)
# MD5 的 deprecation 警告是协议要求（qtunnel 用 MD5 派生 key），忽略即可；
# 但编译失败时必须能看到原因，所以先落盘再按需回显
if ! swiftc "${SWIFT_FILES[@]}" -o "$TMPDIR_RUN/qtunnel_test" -framework Network \
        >"$TMPDIR_RUN/swiftc.log" 2>&1; then
    echo "--- swiftc 错误输出 ---" >&2
    grep -E "error:" "$TMPDIR_RUN/swiftc.log" >&2 || tail -20 "$TMPDIR_RUN/swiftc.log" >&2
    die "编译 Swift harness 失败"
fi

echo "---"
"$TMPDIR_RUN/qtunnel_test"
