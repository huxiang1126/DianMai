#!/bin/bash
set -eu -o pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -target arm64-apple-macos26.0 -parse-as-library Sources/{Binding,Brush,Thought,Placement,Hardware,Ink,Logic,ReceiverAudio,Target}.swift Tests/ThoughtCheck.swift -o build/check-thought
build/check-thought
