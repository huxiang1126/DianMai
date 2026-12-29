#!/bin/bash
set -eu -o pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -target arm64-apple-macos26.0 -typecheck Sources/*.swift
swiftc -target arm64-apple-macos26.0 -parse-as-library Sources/Binding.swift Sources/Logic.swift Tests/LogicCheck.swift -o build/check-logic
build/check-logic
