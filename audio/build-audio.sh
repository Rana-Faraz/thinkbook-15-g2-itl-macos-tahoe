#!/bin/bash
# Builds ThinkBookStudio.driver (CoreAudio HAL plugin with zero-TCC 'tbRB' bridge)
# and TBAudioEngine (6-band EQ + Dynamics + Limiter + Volume Sync + AirPods Hi-Fi Mic Lock).
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build/ThinkBookStudio.driver/Contents/MacOS
cat << 'PLIST' > build/ThinkBookStudio.driver/Contents/Info.plist
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>English</string>
	<key>CFBundleExecutable</key><string>ThinkBookStudio</string>
	<key>CFBundleIdentifier</key><string>org.thinkbook.ThinkBookStudio</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>ThinkBookStudio</string>
	<key>CFBundlePackageType</key><string>BNDL</string>
	<key>CFBundleShortVersionString</key><string>1.0.0</string>
	<key>CFBundleVersion</key><string>100</string>
	<key>CFPlugInFactories</key>
	<dict><key>7f4d2c10-9a49-4e67-8fdd-aed1194c4408</key><string>BlackHole_Create</string></dict>
	<key>CFPlugInTypes</key>
	<dict><key>443ABAB8-E7B3-491A-B985-BEB9187030DB</key><array><string>7f4d2c10-9a49-4e67-8fdd-aed1194c4408</string></array></dict>
</dict>
</plist>
PLIST

clang -arch x86_64 -O2 -bundle -mmacosx-version-min=13.0 \
  -DkDriver_Name='"ThinkBookStudio"' \
  -DkPlugIn_BundleID='"org.thinkbook.ThinkBookStudio"' \
  -DkHas_Driver_Name_Format=false \
  -DkDevice_Name='"ThinkBook Studio Speakers"' \
  -DkDevice2_Name='"ThinkBook Studio Mirror"' \
  -DkDevice_HasInput=false -DkDevice_HasOutput=true \
  -DkDevice2_HasInput=false -DkDevice2_HasOutput=false -DkDevice2_IsHidden=true \
  -DkNumber_Of_Channels=2 -DkEnableVolumeControl=true -DkSampleRates='48000, 44100' \
  -framework CoreAudio -framework CoreFoundation -framework Accelerate \
  ThinkBookStudio.c -o build/ThinkBookStudio.driver/Contents/MacOS/ThinkBookStudio

clang -arch x86_64 -O2 -fobjc-arc -mmacosx-version-min=13.0 \
  -framework Foundation -framework AppKit -framework CoreAudio -framework AudioToolbox \
  TBAudioEngine.m -o build/TBAudioEngine

echo "Built build/ThinkBookStudio.driver and build/TBAudioEngine."
echo "Sign both with your AMFIAnchor CA (rcodesign) before installing to /Library/Audio/Plug-Ins/HAL and /usr/local/bin."
