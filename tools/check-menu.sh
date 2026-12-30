#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -target arm64-apple-macos26.0 -parse-as-library \
  Sources/{Binding,Brush,Commands,Desk,Hardware,Ink,Logic,MenuPanel,MenuSample,Placement,QuickSettings,ReceiverAudio,Target,Thought}.swift \
  Tests/MenuCheck.swift -o build/check-menu
build/check-menu
