#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
swift="$(xcrun --find swift)"
host="$(dirname "$swift")/../lib/swift/host"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
exec "$swift" -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" \
    "$repo/scripts/ArchitectureCheck.swift" "$repo/LocalPaste" "$@"
