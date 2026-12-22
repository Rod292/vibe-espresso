#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
swiftc ../Cafe/Hub.swift ../Cafe/CoffeeProfile.swift ../Cafe/ExtractionTrace.swift TraceTests.swift -o "$work/check"
"$work/check" "$@"
