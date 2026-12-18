#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
binary="$(mktemp -t agora-audio-encoder)"
trap 'rm -f "$binary"' EXIT
swiftc -parse-as-library Sources/AudioPartEncoder.swift Tests/AudioPartEncoderRegression.swift -o "$binary"
"$binary"
