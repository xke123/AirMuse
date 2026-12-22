#!/usr/bin/env bash
# M.log macOS – Build & bundle script
# Usage:
#   bash scripts/build.sh            # debug build, bundle and launch
#   bash scripts/build.sh --release  # release build, bundle and launch
#   bash scripts/build.sh --no-open  # build + bundle, don't auto-launch
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(dirname "$SCRIPT_DIR")"
APP_NAME="M.log"
BUNDLE_NAME="Music.log"
BUNDLE_ID="com.mlog.macos"

CONFIG="debug"
AUTO_OPEN=true

for arg in "$@"; do
  case "$arg" in
    --release)  CONFIG="release" ;;
    --no-open)  AUTO_OPEN=false ;;
  esac
done

cd "$PKG_DIR"

# ── 1. Stop currently running M.log / legacy AirMuse process ───────────────
stop_running_app() {
  for proc_name in "$APP_NAME" "AirMuse"; do
    local pids
    pids="$(pgrep -x "$proc_name" 2>/dev/null || true)"
    if [[ -z "$pids" ]]; then
      killall -TERM "$proc_name" >/dev/null 2>&1 && sleep 0.5 || true
      killall -KILL "$proc_name" >/dev/null 2>&1 || true
      continue
    fi

    echo "🛑 Stopping running $proc_name (PID: $(echo "$pids" | tr '\n' ' ' | sed 's/ *$//')) …"
    pkill -TERM -x "$proc_name" >/dev/null 2>&1 || true

    local waited=0
    while pgrep -x "$proc_name" >/dev/null 2>&1 && [[ "$waited" -lt 15 ]]; do
      sleep 0.1
      waited=$((waited + 1))
    done

    if pgrep -x "$proc_name" >/dev/null 2>&1; then
      echo "⚠️ Force killing $proc_name …"
      pkill -KILL -x "$proc_name" >/dev/null 2>&1 || true
      sleep 0.2
    fi

    echo "✅ Previous $proc_name process stopped"
  done
}

stop_running_app

# ── 2. Build & bundle ────────────────────────────────────────────────────────
echo "🔨 Building ${APP_NAME} (${CONFIG}) …"
swift build --disable-sandbox -c "$CONFIG" --product "$APP_NAME" 2>&1
echo "✅ Build succeeded (${CONFIG})"

# ── Locate the compiled binary & resource bundles ────────────────────────────
BIN_DIR="$(swift build --disable-sandbox -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/$APP_NAME"
if [[ ! -x "$BIN" ]]; then
  echo "❌ Binary not found at $BIN"
  exit 1
fi

# ── Create .app bundle structure ─────────────────────────────────────────────
APP_BUNDLE="$PKG_DIR/build/$BUNDLE_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

rm -rf "$APP_BUNDLE" "$PKG_DIR/build/$APP_NAME.app"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN" "$MACOS_DIR/$APP_NAME"

# Copy SwiftPM resource bundles (e.g., M.log_DesignSystem.bundle)
for bundle in "$BIN_DIR"/"${APP_NAME}"_*.bundle; do
  if [[ -d "$bundle" ]]; then
    cp -R "$bundle" "$RESOURCES_DIR/"
    echo "📎 Bundled resource: $(basename "$bundle")"
  fi
done

# Copy Music.Log transparent app icon bundle
REPO_ROOT="$(dirname "$PKG_DIR")"
ICON_ICNS="$REPO_ROOT/icon/MusicLog_Transparent.icns"
if [[ ! -f "$ICON_ICNS" ]]; then
  echo "❌ App icon not found at $ICON_ICNS"
  exit 1
fi
cp "$ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"
echo "🎨 Bundled app icon: $(basename "$ICON_ICNS") -> AppIcon.icns"

# ── Write Info.plist & localized display names ────────────────────────────────
cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>zh-Hans</string>
    <string>zh-Hant</string>
  </array>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleName</key>
  <string>Music.log</string>
  <key>CFBundleDisplayName</key>
  <string>Music.log</string>
  <key>LSHasLocalizedDisplayName</key>
  <true/>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>26.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAppleMusicUsageDescription</key>
  <string>Music.log needs access to Apple Music to play and browse your music library.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Music.log captures system audio playback in real time to drive the Liquid Glass music visualizer.</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>M.log Callback</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>mlog</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

mkdir -p "$RESOURCES_DIR/en.lproj" "$RESOURCES_DIR/zh-Hans.lproj" "$RESOURCES_DIR/zh-Hant.lproj"
cat > "$RESOURCES_DIR/en.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "Music.log";
"CFBundleName" = "Music.log";
"NSAppleMusicUsageDescription" = "Music.log needs access to Apple Music to play and browse your music library.";
"NSAudioCaptureUsageDescription" = "Music.log captures system audio playback in real time to drive the Liquid Glass music visualizer.";
STRINGS

for zh_dir in "$RESOURCES_DIR/zh-Hans.lproj" "$RESOURCES_DIR/zh-Hant.lproj"; do
  cat > "$zh_dir/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "乐志";
"CFBundleName" = "乐志";
"NSAppleMusicUsageDescription" = "乐志需要访问 Apple Music 以播放和浏览您的音乐资料库。";
"NSAudioCaptureUsageDescription" = "乐志需要实时采集系统音频输出，以驱动液态玻璃音乐动效。";
STRINGS
done

# Ad-hoc sign bundle so macOS allows launching when double-clicked
codesign --force --deep --sign - "$APP_BUNDLE" 2>/dev/null || true

# ── Install fresh copy to /Applications ───────────────────────────────────────
INSTALL_DIR="/Applications"
INSTALLED_APP="$INSTALL_DIR/$BUNDLE_NAME.app"
for old_app in "$INSTALLED_APP" "$INSTALL_DIR/$APP_NAME.app" "$INSTALL_DIR/AirMuse.app" "$INSTALL_DIR/乐志.app"; do
  if [[ -e "$old_app" ]]; then
    rm -rf "$old_app"
    echo "🗑️ Removed old app: $old_app"
  fi
done
ditto "$APP_BUNDLE" "$INSTALLED_APP"
echo "📥 Installed app to: $INSTALLED_APP"

# Refresh LaunchServices registration so macOS picks up the updated bundle & localized name
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -f "$APP_BUNDLE" >/dev/null 2>&1 || true
  "$LSREGISTER" -f "$INSTALLED_APP" >/dev/null 2>&1 || true
fi

echo "📦 App bundle created at: $APP_BUNDLE"

# ── 3. Launch ────────────────────────────────────────────────────────────────
if $AUTO_OPEN; then
  echo "🚀 Launching $APP_NAME from $INSTALLED_APP …"
  open -n "$INSTALLED_APP"
fi
