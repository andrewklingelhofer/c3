#!/usr/bin/env bash
# Compile both apps without a signing identity. Requires macOS and Xcode 26+.
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --package-path Packages/OtoniKit
xcodebuild -project C3.xcodeproj -scheme C3Mac -configuration Debug \
    -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project C3.xcodeproj -scheme C3IOS -configuration Debug \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
