#!/usr/bin/env bash
# Run after `flutter create` on the macOS build machine. Applies Starloom's
# iOS settings to the generated ios/ folder.
set -euo pipefail
cd "$(dirname "$0")/../.."

PLIST=ios/Runner/Info.plist
pb() { /usr/libexec/PlistBuddy -c "$1" "$PLIST" 2>/dev/null || true; }

# Keep playing with the screen locked / app in the background.
pb "Delete :UIBackgroundModes"
pb "Add :UIBackgroundModes array"
pb "Add :UIBackgroundModes:0 string audio"

# Show "On My iPhone > Starloom" in Files and in Apple Devices on Windows,
# so songs can be copied straight into the app.
pb "Delete :UIFileSharingEnabled"
pb "Add :UIFileSharingEnabled bool true"
pb "Delete :LSSupportsOpeningDocumentsInPlace"
pb "Add :LSSupportsOpeningDocumentsInPlace bool true"

# Sync with Starloom on your PC over home Wi-Fi.
pb "Delete :NSLocalNetworkUsageDescription"
pb "Add :NSLocalNetworkUsageDescription string Starloom connects to Starloom on your PC or other phones on the same Wi-Fi, and to speakers like Google Home, to sync, share and play your music."
# Finding Google Cast speakers / TVs with Bonjour.
pb "Delete :NSBonjourServices"
pb "Add :NSBonjourServices array"
pb "Add :NSBonjourServices:0 string _googlecast._tcp"
pb "Delete :NSAppTransportSecurity"
pb "Add :NSAppTransportSecurity dict"
pb "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true"
# The party YouTube panel loads plain-http party pages (127.0.0.1 / LAN IPs).
pb "Add :NSAppTransportSecurity:NSAllowsArbitraryLoadsInWebContent bool true"

# starloom:// links (the party page's "Open in Starloom" button).
pb "Delete :CFBundleURLTypes"
pb "Add :CFBundleURLTypes array"
pb "Add :CFBundleURLTypes:0 dict"
pb "Add :CFBundleURLTypes:0:CFBundleURLName string com.ftsfrosty.starloom"
pb "Add :CFBundleURLTypes:0:CFBundleURLSchemes array"
pb "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string starloom"
# Links are handled by the app_links plugin, not Flutter's router.
pb "Delete :FlutterDeepLinkingEnabled"
pb "Add :FlutterDeepLinkingEnabled bool false"

pb "Delete :CFBundleDisplayName"
pb "Add :CFBundleDisplayName string Starloom"
pb "Delete :ITSAppUsesNonExemptEncryption"
pb "Add :ITSAppUsesNonExemptEncryption bool false"

# The audio engine needs iOS 15+.
sed -i '' -E 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = 15.0;/g' ios/Runner.xcodeproj/project.pbxproj
if [ -f ios/Podfile ]; then
  sed -i '' -E "s/^#? *platform :ios, '[0-9.]+'/platform :ios, '15.0'/" ios/Podfile
fi

# App icon: one 1024px image, Xcode makes the other sizes.
ICONSET=ios/Runner/Assets.xcassets/AppIcon.appiconset
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
cp tool/icon/icon-1024.png "$ICONSET/icon-1024.png"
cat > "$ICONSET/Contents.json" <<'JSON'
{
  "images": [
    { "filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }
  ],
  "info": { "author": "xcode", "version": 1 }
}
JSON

echo "--- Info.plist after patch ---"
/usr/libexec/PlistBuddy -c "Print" "$PLIST" | head -80
grep -m3 IPHONEOS_DEPLOYMENT_TARGET ios/Runner.xcodeproj/project.pbxproj
