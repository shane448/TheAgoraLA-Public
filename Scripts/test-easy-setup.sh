#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
binary="$(mktemp -t agora-easy-setup)"
trap 'rm -f "$binary"' EXIT
swiftc -parse-as-library Sources/EasySetupPlanner.swift Sources/PodcastImportService.swift Sources/TranscriptFormats.swift Sources/Models.swift Tests/EasySetupRegression.swift -o "$binary"
"$binary"
