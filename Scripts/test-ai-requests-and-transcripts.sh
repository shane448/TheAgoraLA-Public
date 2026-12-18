#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
binary="$(mktemp -t agora-ai-requests)"
trap 'rm -f "$binary"' EXIT
swiftc -parse-as-library Sources/Models.swift Sources/TranscriptFormats.swift Sources/AIRequestSupport.swift Tests/AIRequestAndTranscriptRegression.swift -o "$binary"
"$binary"
