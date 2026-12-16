#!/usr/bin/env bash
# Portable subset for machines without Xcode or CryptoKit.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
core="$root/Packages/OtoniKit/Sources/OtoniCore"
tests="$root/Packages/OtoniKit/Tests/OtoniCoreTests"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
sources=( "$core"/{Constants,PairingInvite,Messages,RemoteControls,InputSequencer,SessionPolicy}.swift )
swiftc -frontend -parse "$root"/Apps/iOS/Sources/*.swift
swiftc -frontend -parse "$root"/Apps/Mac/Sources/*.swift "$root"/Apps/Mac/Sources/UI/*.swift
mkdir -p Sources/OtoniCore Tests/OtoniCoreTests
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "OtoniCore", targets: [
    .target(name: "OtoniCore"),
    .testTarget(name: "OtoniCoreTests", dependencies: ["OtoniCore"])
], swiftLanguageModes: [.v5])
SWIFT
cp "${sources[@]}" Sources/OtoniCore/
cp "$tests"/{PairingLink,RemoteControls,InputSequencer,SessionPolicy}Tests.swift Tests/OtoniCoreTests/
swift test

# Type-check and drive the real coordinator with deterministic transport doubles.
grep -vE '^(import UIKit|import OtoniCore|import Combine)' \
    "$root/Apps/iOS/Sources/HostConnection.swift" > HostConnection.swift
swiftc -swift-version 5 -parse-as-library HostConnection.swift "$root/tools/tests/TransportHarness.swift" \
    "$core"/{Messages,Constants,SessionPolicy}.swift -o transport
./transport
