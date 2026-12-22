#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -f "$temp/ClipboardCacheTests"; rmdir "$temp"' EXIT
swiftc -swift-version 6 Sources/SysPulse/Plugins/ClipboardCache{Usage,Monitor}.swift \
    Tests/ClipboardCacheTests.swift -o "$temp/ClipboardCacheTests"
"$temp/ClipboardCacheTests"
