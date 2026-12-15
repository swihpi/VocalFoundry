#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Tests/Live
swiftc -swift-version 6 -module-cache-path "$PWD/.cache" Sources/VocalFoundry/{Model,Production,Audio,Tools,WordReview,Studio,Inserts,Workflow,Mixer}.swift Tests/resilience.swift -o Tests/Live/resilience
Tests/Live/resilience
