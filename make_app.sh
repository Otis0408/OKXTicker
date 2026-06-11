#!/bin/zsh
# 编译并打包成 OKXTicker.app
set -e
cd "$(dirname "$0")"

swift build -c release

APP=OKXTicker.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/OKXTicker "$APP/Contents/MacOS/OKXTicker"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>OKXTicker</string>
    <key>CFBundleIdentifier</key>
    <string>local.otis.okxticker</string>
    <key>CFBundleName</key>
    <string>OKXTicker</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --sign - "$APP" 2>/dev/null || true
echo "打包完成: $(pwd)/$APP"

rm -rf /Applications/OKXTicker.app
cp -R "$APP" /Applications/
echo "已安装到 /Applications/OKXTicker.app"
