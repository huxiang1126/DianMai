#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/views
swiftc -O -target arm64-apple-macos26.0 -parse-as-library Sources/{Binding,Brush,Thought,Placement,Hardware,Ink,Logic,ReceiverAudio,Target}.swift Tests/Preview.swift -o build/preview
build/preview
