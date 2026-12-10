#!/usr/bin/env bash
# Fails when the line coverage of the app's non-view code is below the minimum (ZEN-073), stricter than JaCoCo's 80%
# in the back end. Usage: scripts/coverage-check.sh <path.xcresult> [minimum percent, default 90]
#
# Measured: every source file of ZenmoApp.app except
#   - Sources/Screens/**/*View.swift   SwiftUI views (`*ViewModel.swift` files there are measured)
#   - Sources/ZenmoApp.swift   the app entry point
#   - Sources/Auth/KeychainService.swift   an unsigned build (CI) may have no Keychain access, and then its tests are
#     skipped
# Logic inside a view file is never measured: "keep logic out of views" (view models, formatters and request building
# go in other files, which are then measured automatically) is a convention this script cannot enforce.
# Prints a per-file table (also usable in $GITHUB_STEP_SUMMARY) and the total.
set -euo pipefail

result=${1:?usage: coverage-check.sh <path.xcresult> [minimum percent]}
minimum=${2:-90}
excluded='/Sources/(Screens/.+View|ZenmoApp|Auth/KeychainService)\.swift$'

report=$(xcrun xccov view --report --json "$result" | jq --arg excluded "$excluded" '
  [.targets[] | select(.name == "ZenmoApp.app") | .files[] | select(.path | test($excluded) | not)
   | {name, covered: .coveredLines, lines: .executableLines}]
  | sort_by(.name)
  | {files: ., covered: (map(.covered) | add // 0), lines: (map(.lines) | add // 0)}')

lines=$(jq '.lines' <<< "$report")
if [ "$lines" -eq 0 ]; then
  echo "No measured source files in $result (is coverage enabled for ZenmoApp.app?)" >&2
  exit 1
fi

echo '| File | Covered | Lines | Coverage |'
echo '|---|---:|---:|---:|'
jq -r '.files[] | "| \(.name) | \(.covered) | \(.lines) | \(if .lines > 0 then (.covered * 1000 / .lines | floor) / 10 else 100 end)% |"' \
  <<< "$report"
jq -r --arg minimum "$minimum" \
  '"| **Total** (minimum \($minimum)%) | \(.covered) | \(.lines) | **\((.covered * 1000 / .lines | floor) / 10)%** |"' \
  <<< "$report"

if jq -e --argjson minimum "$minimum" '.covered * 100 < $minimum * .lines' <<< "$report" > /dev/null; then
  echo
  echo "Line coverage of the non-view code is below ${minimum}%." >&2
  exit 1
fi
