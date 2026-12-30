#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
BUILD_DIR="$ROOT/.build"
APP="$BUILD_DIR/水懒空间清理.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Resources/AppIcon.icns" "$ROOT/Resources/AppMark.png" "$ROOT/Resources/StatusIcon.png" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDisplayName</key><string>水懒空间清理</string>
<key>CFBundleName</key><string>水懒空间清理</string>
<key>CFBundleExecutable</key><string>OtterClear</string>
<key>CFBundleIdentifier</key><string>local.otter.clear</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.12</string>
<key>CFBundleVersion</key><string>13</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>统计下载目录中的安装包，并在你确认后清理所选项目。</string>
</dict></plist>
PLIST
/usr/bin/xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 \
  -module-cache-path "$BUILD_DIR/module-cache" \
  "$ROOT/Sources/OtterClear/Cleaner.swift" "$ROOT/Sources/OtterClear/Panels.swift" \
  -o "$APP/Contents/MacOS/OtterClear"
/usr/bin/xattr -cr "$APP"
/usr/bin/codesign --force --sign - "$APP" >/dev/null
printf '%s\n' "$APP"
