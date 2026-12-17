#!/usr/bin/env bash
# 本地 / CI 构建脚本：生成 Xcode 工程 → 编译 → 打包未签名 IPA
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found. Install with: brew install xcodegen"
  exit 1
fi

xcodegen generate --spec project.yml

xcodebuild \
  -project GitDnsVPN.xcodeproj \
  -scheme GitDnsVPN \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  clean build

rm -rf Payload GitDnsVPN.ipa
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/GitDnsVPN.app Payload/
rm -rf Payload/GitDnsVPN.app/_CodeSignature || true
zip -qry GitDnsVPN.ipa Payload
ls -lh GitDnsVPN.ipa
echo "PlugIns:"
ls -la Payload/GitDnsVPN.app/PlugIns || true