#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
sed 's@private static let cacheFolder = .*@private static let cacheFolder = URL(fileURLWithPath: CommandLine.arguments[1])@' "${HUB_SOURCE:-../Cafe/Hub.swift}" > "$work/Hub.swift"
swiftc -Onone -enforce-exclusivity=checked "$work/Hub.swift" ../Cafe/CoffeeProfile.swift BagActions.swift -o "$work/check"
"$work/check" "$work/data" "${1:-save}"
