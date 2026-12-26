#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
binary="$(mktemp -t agora-app-update)"
trap 'rm -f "$binary"' EXIT
swiftc -parse-as-library Sources/AppUpdateCheck.swift Tests/AppUpdateRegression.swift -o "$binary"
"$binary"
