#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mode="${1:-run}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
derived_data="${TMPDIR:-/tmp}/llm-bakeoff-derived"
app="$derived_data/Build/Products/Debug/LLM Bakeoff.app"
xcodebuild -project "$project_root/NativeApp/LLMBakeoff.xcodeproj" -scheme 'LLM Bakeoff' -configuration Debug -derivedDataPath "$derived_data" CODE_SIGNING_ALLOWED=NO build
case "$mode" in
  run) open -n "$app" ;;
  --verify) open -n "$app"; sleep 1; pgrep -f "$app/Contents/MacOS/LLM Bakeoff" >/dev/null ;;
  --debug) lldb -- "$app/Contents/MacOS/LLM Bakeoff" ;;
  --logs) open -n "$app"; log stream --info --style compact --predicate 'process == "LLM Bakeoff"' ;;
  --telemetry) open -n "$app"; log stream --info --style compact --predicate 'subsystem == "local.llmbakeoff.app"' ;;
  *) printf '%s\n' 'Usage: script/build_and_run.sh [--verify|--debug|--logs|--telemetry]' >&2; exit 2 ;;
esac
