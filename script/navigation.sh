#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Tests/Live
swiftc -D LAYOUT_TEST -swift-version 6 -module-cache-path "$PWD/.cache" Sources/VocalFoundry/*.swift Tests/navigation.swift -o Tests/Live/navigation
Tests/Live/navigation
