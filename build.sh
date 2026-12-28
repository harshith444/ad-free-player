#!/bin/bash
# Builds "Ad free player.app" into ./build
set -euo pipefail
cd "$(dirname "$0")"
NAME="Ad free player"
rm -rf build; C="build/$NAME.app/Contents"; mkdir -p "$C/MacOS" "$C/Resources"

# Some versions of Apple's Command Line Tools leave an old file behind that stops Swift
# from compiling ("redefinition of module"). This hides it for this build only.
FLAGS=()
D=/Library/Developer/CommandLineTools/usr/include/swift
if [ "$(xcode-select -p 2>/dev/null)" = /Library/Developer/CommandLineTools ] && [ -f $D/module.modulemap ] && [ -f $D/bridging.modulemap ]; then
  touch build/empty.modulemap
  cat > build/overlay.yaml <<Y
{"version":0,"case-sensitive":"false","roots":[{"name":"$D","type":"directory","contents":[{"name":"module.modulemap","type":"file","external-contents":"$PWD/build/empty.modulemap"}]}]}
Y
  FLAGS=(-vfsoverlay "$PWD/build/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$PWD/build/overlay.yaml")
fi

swiftc ${FLAGS[@]+"${FLAGS[@]}"} -swift-version 5 -O Sources/*.swift -o "$C/MacOS/AdFreePlayer"

"$C/MacOS/AdFreePlayer" --icon build/icon.png
sips -z 512 512 build/icon.png >/dev/null
sips -s format icns build/icon.png --out "$C/Resources/AppIcon.icns" >/dev/null
cat > "$C/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.harshith.adfreeplayer</string>
<key>CFBundleName</key><string>Ad free player</string>
<key>CFBundleExecutable</key><string>AdFreePlayer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>3.0</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>For voice search: say a song and it is searched for. The microphone is only on while you do that.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Turns what you say into words to search for.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
# macOS remembers "allow the microphone" per signature. Your own Apple certificate, if you have one, stays the same with every build.
ID=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/{print $2; exit}')
{ [ -n "$ID" ] && codesign --force -s "$ID" "build/$NAME.app" 2>/dev/null; } || codesign --force -s - "build/$NAME.app" 2>/dev/null
echo "Built build/$NAME.app"
