#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  同花损 · macOS .app 构建脚本
#
#    bash tools/build-macos-app.sh
#
#  产物： dist/同花损.app
#  特性： SwiftUI / AppKit 原生客户端（macOS 12+）
#         内嵌 Node 运行时（BUNDLE_NODE=0 可跳过，改用系统 Node）
#         自动生成图标、Info.plist、临时签名
#
#  可选环境变量：
#    BUNDLE_NODE=0      不内嵌 node（体积小，但目标机器要装 Node 20+）
#    UNIVERSAL=1        尝试编译 arm64 + x86_64 通用二进制（内嵌 node 仍是本机架构）
#    NODE=/path/to/node 指定要内嵌的 node
# ═══════════════════════════════════════════════════════════════
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

APP_NAME="同花损"
BUNDLE_ID="com.tonghuakui.app"
DIST="$ROOT/dist"
BUILD_TMP="$(mktemp -d)"
APP="$BUILD_TMP/$APP_NAME.app"
MACOS_DIR="$APP/Contents/MacOS"
RES_DIR="$APP/Contents/Resources"
APP_RES="$RES_DIR/app"
trap 'rm -rf "$BUILD_TMP"' EXIT

echo "════════════════════════════════════════════"
echo "  构建 $APP_NAME.app"
echo "  项目根目录：$ROOT"
echo "════════════════════════════════════════════"

# ── 0. 工具检查 ──
command -v swiftc >/dev/null 2>&1 || { echo "❌ 需要 Xcode Command Line Tools：xcode-select --install"; exit 1; }
command -v iconutil >/dev/null 2>&1 || { echo "❌ 需要 iconutil（macOS 自带）"; exit 1; }

NODE_BIN="${NODE:-}"
if [ -z "$NODE_BIN" ]; then
  if command -v node >/dev/null 2>&1; then NODE_BIN="$(command -v node)"
  elif [ -x $HOME/.local/share/dsh/node/bin/node ]; then
    NODE_BIN=$HOME/.local/share/dsh/node/bin/node
  fi
fi
echo "  Node       ：${NODE_BIN:-（无，将只用系统 Node）}  $([ -n "$NODE_BIN" ] && "$NODE_BIN" -v || true)"
VERSION="$("${NODE_BIN:-node}" -e "process.stdout.write(require('./server/src/config').VERSION)")"

# ── 1. 目录骨架 ──
mkdir -p "$MACOS_DIR" "$APP_RES" "$DIST"

# ── 2. 拷贝运行时资源（服务端 + 客户端 + 文档 + 工具）──
echo "  → 拷贝 server / client / docs / tools"
for d in server client; do
  rsync -a --exclude '.DS_Store' --exclude 'data/' "$ROOT/$d" "$APP_RES/"
done
mkdir -p "$APP_RES/data"
for f in README.md PROTOCOL.md DESIGN.md LICENSE NOTICE.md; do
  [ -f "$ROOT/$f" ] && cp "$ROOT/$f" "$APP_RES/"
done
for d in docs tools; do
  [ -d "$ROOT/$d" ] && rsync -a --exclude '.DS_Store' --exclude 'data/' "$ROOT/$d" "$APP_RES/"
done

# ── 3. 内嵌 Node ──
if [ "${BUNDLE_NODE:-1}" = "1" ] && [ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ]; then
  echo "  → 内嵌 Node 运行时（$(du -h "$NODE_BIN" | cut -f1)）"
  cp "$NODE_BIN" "$RES_DIR/node"
  chmod +x "$RES_DIR/node"
  node_license="${NODE_LICENSE:-$(dirname "$NODE_BIN")/../LICENSE}"
  if [ -f "$node_license" ]; then
    cp "$node_license" "$RES_DIR/NODE-LICENSE.txt"
  else
    echo "  ⚠️ 未找到 Node.js 许可证；发布前请用 NODE_LICENSE 指定所内嵌版本的许可证。"
  fi
else
  echo "  → 跳过内嵌 Node（将使用目标机器已安装的 Node）"
fi

# ── 4. 图标 ──
echo "  → 打包现有图标"
ICON_PNG="$ROOT/docs/screenshots/app-icon.png"
ICONSET="$BUILD_TMP/icon.iconset"
mkdir -p "$ICONSET"
for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$ICON_PNG" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  sips -z "$((sz*2))" "$((sz*2))" "$ICON_PNG" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RES_DIR/icon.icns"

# Use native pixel sizes in the 28 pt toolbar slot. Trim the Dock icon's outer padding.
TITLE_LOGO="$BUILD_TMP/title-logo-source.png"
sips -c 880 880 "$ICON_PNG" --out "$TITLE_LOGO" >/dev/null
sips -z 28 28 "$TITLE_LOGO" --out "$RES_DIR/title-logo.png" >/dev/null
sips -z 56 56 "$TITLE_LOGO" --out "$RES_DIR/title-logo@2x.png" >/dev/null

# ── 5. 编译 Swift 外壳 ──
echo "  → 编译 SwiftUI 原生客户端"
SWIFT_SRC=("$ROOT/tools/macos-app/main.swift" "$ROOT/tools/macos-app/GameSession.swift")
TARGET_ARCH="$(uname -m)"
compile() { # $1=target triple  $2=输出
  swiftc -O -parse-as-library -swift-version 5 -target "$1" \
    -framework Cocoa -framework SwiftUI \
    "${SWIFT_SRC[@]}" -o "$2"
}
if [ "${UNIVERSAL:-0}" = "1" ] && [ "$TARGET_ARCH" = "arm64" ]; then
  if compile "arm64-apple-macos12.0"  "$BUILD_TMP/ths-arm64" \
     && compile "x86_64-apple-macos12.0" "$BUILD_TMP/ths-x64"; then
    lipo -create "$BUILD_TMP/ths-arm64" "$BUILD_TMP/ths-x64" -output "$MACOS_DIR/$APP_NAME"
    echo "     通用二进制（arm64 + x86_64）"
  else
    echo "     x86_64 编译失败，回退单架构"
    compile "arm64-apple-macos12.0" "$MACOS_DIR/$APP_NAME"
  fi
else
  compile "${TARGET_ARCH}-apple-macos12.0" "$MACOS_DIR/$APP_NAME"
fi
chmod +x "$MACOS_DIR/$APP_NAME"

# ── 6. Info.plist ──
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>$APP_NAME</string>
	<key>CFBundleDisplayName</key><string>$APP_NAME</string>
	<key>CFBundleExecutable</key><string>$APP_NAME</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleVersion</key><string>$VERSION</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleSignature</key><string>????</string>
	<key>CFBundleIconFile</key><string>icon</string>
	<key>LSMinimumSystemVersion</key><string>12.0</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSHumanReadableCopyright</key><string>同花损 TongHuaSun $VERSION · 虚构行情，仅供娱乐</string>
	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSAllowsArbitraryLoads</key><true/>
		<key>NSAllowsLocalNetworking</key><true/>
	</dict>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

# ── 7. 临时签名（本机可直接双击运行）──
echo "  → 临时签名（ad-hoc）"
xattr -cr "$APP"
if [ -x "$RES_DIR/node" ]; then
  codesign --force --sign - "$RES_DIR/node"
fi
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

# 在无文件同步扩展属性的临时目录签名并压缩，确保发行归档完整。
ARCH="$(lipo -archs "$MACOS_DIR/$APP_NAME" | tr ' ' '-')"
ARCHIVE="$DIST/TongHuaSun-macos-$ARCH-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$BUILD_TMP/app.zip"
mv -f "$BUILD_TMP/app.zip" "$ARCHIVE"
rm -rf "$DIST/$APP_NAME.app"
ditto --norsrc "$APP" "$DIST/$APP_NAME.app"
APP="$DIST/$APP_NAME.app"

# ── 8. 报告 ──
SIZE="$(du -sh "$APP" | cut -f1)"
echo
echo "════════════════════════════════════════════"
echo "  ✅ 构建完成：$APP"
echo "     发行包  ：$ARCHIVE"
echo "     体积    ：$SIZE"
echo "     架构    ：$(lipo -archs "$MACOS_DIR/$APP_NAME" 2>/dev/null || echo "$TARGET_ARCH")"
echo "     内嵌Node：$([ -f "$RES_DIR/node" ] && echo 是 || echo 否)"
echo
echo "  双击运行，或：open \"$APP\""
echo "  首次打开如被 Gatekeeper 拦：右键 → 打开；或执行"
echo "     xattr -dr com.apple.quarantine \"$APP\""
echo "════════════════════════════════════════════"
