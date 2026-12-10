#!/usr/bin/env bash
# Fails when the line coverage of the app's non-view code is below the minimum (ZEN-073), stricter than JaCoCo's 80%
# in the back end. Usage: scripts/coverage-check.sh <path.xcresult> [minimum percent, default 90]
#
# Measured: every source file of ZenmoApp.app except
#   - *View.swift   SwiftUI views (keep logic out of them: view models, formatters and request building go in other
#                   files, which are then measured automatically)
#   - ZenmoApp.swift   the app entry point
#   - KeychainService.swift   an unsigned build (CI) has no Keychain access, so its tests are skipped there
# Prints a per-file table (also usable in $GITHUB_STEP_SUMMARY) and the total.
set -euo pipefail

result=${1:?usage: coverage-check.sh <path.xcresult> [minimum percent]}
minimum=${2:-90}
excluded='(View|/ZenmoApp|/KeychainService)\.swift$'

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
