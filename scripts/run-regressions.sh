#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="${LOCALPASTE_TEST_OUTPUT:-$(mktemp -d /tmp/LocalPasteRegression.XXXXXX)}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
sdk_dir="$(xcrun --sdk macosx --show-sdk-path)"
sources=()
while IFS= read -r -d '' source; do
    [[ "$source" == "$repo_dir/LocalPaste/LocalPasteApp.swift" ]] || sources+=("$source")
done < <(find "$repo_dir/LocalPaste" -type f -name '*.swift' -print0)
if [[ "${1:-}" == "--portfolio" ]]; then
    portfolio="$repo_dir/output/portfolio"
    renders="$(mktemp -d "$output_dir/portfolio.XXXXXX")"
    for entry in RenderCover RenderDemo; do
        xcrun swiftc -module-name LocalPaste -parse-as-library -I "$sdk_dir/usr/include/libxml2" \
            "${sources[@]}" "$portfolio/PortfolioFixture.swift" "$portfolio/$entry.swift" -o "$renders/$entry"
        (cd "$repo_dir" && "$renders/$entry" "$renders")
    done
    python3 "$repo_dir/Tests/verify-portfolio.py" "$renders"
    exit 0
fi
"$repo_dir/scripts/check-architecture.sh" --compile
xcrun swiftc -O -module-name LocalPaste -parse-as-library \
    "$repo_dir/Tests/LegacyModels.swift" "$repo_dir/Tests/LegacyFixtureMain.swift" -o "$output_dir/legacy-fixture"
fixture_dir="$output_dir/legacy-fixture-$(uuidgen)"
"$output_dir/legacy-fixture" "$fixture_dir"
xcrun swiftc -O -module-name LocalPaste -parse-as-library -I "$sdk_dir/usr/include/libxml2" \
    "${sources[@]}" "$repo_dir"/Tests/*Regressions.swift "$repo_dir/Tests/RegressionMain.swift" -o "$output_dir/regressions"
"$output_dir/regressions" "$fixture_dir"
