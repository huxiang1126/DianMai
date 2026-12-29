#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
out=${1:-build/particles.mp4}
swiftc -O -target arm64-apple-macos26.0 -parse-as-library Sources/{Binding,Brush,Thought,Placement,Hardware,Ink,Logic,ReceiverAudio,Target}.swift Tests/Plume.swift -o build/plume
build/plume | ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s 1440x540 -framerate 60 -i pipe:0 -c:v libx264 -preset fast -crf 13 -pix_fmt yuv420p -movflags +faststart "$out"
