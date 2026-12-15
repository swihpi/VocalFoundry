#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p Tests/Live/Engine
cp Engine/*.py Tests/Live/Engine/
swiftc -D LAYOUT_TEST -swift-version 6 -module-cache-path "$PWD/.cache" Sources/VocalFoundry/*.swift Tests/acceptance.swift -o Tests/Live/acceptance
exec Tests/Live/acceptance "$@"
