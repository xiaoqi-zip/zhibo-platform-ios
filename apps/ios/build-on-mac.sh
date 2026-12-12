#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "此脚本必须在安装了 Xcode 的 macOS 上运行。"
  exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "未找到 xcodebuild，请先安装 Xcode 并执行 xcode-select --install。"
  exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "未找到 XcodeGen，请先执行 brew install xcodegen。"
  exit 1
fi

xcodegen generate
xcodebuild \
  -project ZhiBoPlatform.xcodeproj \
  -scheme ZhiBoPlatform \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  build

if [[ "${1:-}" == "--device" ]]; then
  xcodebuild \
    -project ZhiBoPlatform.xcodeproj \
    -scheme ZhiBoPlatform \
    -configuration Debug \
    -destination 'generic/platform=iOS' \
    -derivedDataPath .build/DerivedData \
    -allowProvisioningUpdates \
    build
  echo "真机工程构建完成。请在 Xcode 中选择 iPhone 14 Pro Max、开发团队与签名后运行。"
else
  xcodebuild \
    -project ZhiBoPlatform.xcodeproj \
    -scheme ZhiBoPlatform \
    -configuration Debug \
    -destination 'platform=iOS Simulator,name=iPhone 14 Pro Max,OS=latest' \
    -derivedDataPath .build/DerivedData \
    CODE_SIGNING_ALLOWED=NO \
    test
  echo "模拟器构建与 XCTest 已完成。摄像头、麦克风、RTMP 和相册保存仍须在真机验证。"
fi
