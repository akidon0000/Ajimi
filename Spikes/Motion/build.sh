#!/bin/bash
# 見本のアプリ、差し込む dylib、カメラの映像を渡すコマンドを .build/ に作る。
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/Ball.app
target=arm64-apple-ios26.0-simulator
xcrun --sdk iphonesimulator clang -fobjc-arc -O2 -Wall -target $target -dynamiclib -framework Foundation -framework CoreMotion MotionAgent.m -o .build/motion-agent.dylib
xcrun --sdk iphonesimulator clang -fobjc-arc -O2 -target $target -dynamiclib -undefined dynamic_lookup -framework Foundation -framework UIKit CameraAgent.m -o .build/camera-agent.dylib
xcrun --sdk macosx swiftc -O -swift-version 5 CameraWriter.swift -o .build/camera-writer
xcrun --sdk iphonesimulator swiftc -O -swift-version 6 -default-isolation MainActor -parse-as-library -target $target BallApp.swift CameraScreen.swift -o .build/Ball.app/Ball
cp Info.plist .build/Ball.app/
codesign -s - -f .build/Ball.app 2>/dev/null
echo "できた: $PWD/.build"
