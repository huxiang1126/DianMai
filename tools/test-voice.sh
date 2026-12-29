#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -target arm64-apple-macos26.0 -parse-as-library Sources/{Binding,Logic,ReceiverAudio,Commands}.swift Tests/VoiceCheck.swift -o build/VoiceCheck
phrase() {
    say -v "$1" -o "build/$2.aiff" "$3"
    ffmpeg -y -loglevel error -i "build/$2.aiff" -ac 1 -ar 16000 -af "adelay=300:all=1,apad=pad_dur=1" -c:a pcm_s16le "build/$2.wav"
}
phrase Tingting send-1 确认发送
phrase Tingting undo-1 撤销
phrase Tingting ignore-1 '不要确认发送'
phrase Tingting ignore-2 '我说的确认发送是什么意思'
phrase Tingting ignore-3 '撤销这两个字'
phrase 'Eddy (中文（中国大陆）)' send-2 确认发送
phrase 'Eddy (中文（中国大陆）)' undo-2 撤销
phrase 'Reed (中文（中国大陆）)' send-3 确认发送
phrase 'Reed (中文（中国大陆）)' undo-3 撤销
phrase Tingting ignore-4 '别撤销'
phrase Tingting ignore-5 '请确认发送的时间'
phrase Tingting ignore-6 '如果我说确认发送'
build/VoiceCheck build/{send,undo,ignore}-*.wav
