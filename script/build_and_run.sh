#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/openskydive.app"
mode="${1:-run}"
case "$mode" in
  run|--verify) pkill -x openskydive 2>/dev/null || true ;;
  --build) ;;
  *) echo "Usage: $0 [--build|--verify]" >&2; exit 2 ;;
esac
swift build -c release --product openskydive
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/openskydive" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/openskydive.icns Resources/Mark.svg "$app/Contents/Resources/"
strip -x "$app/Contents/MacOS/openskydive"
codesign --force --sign - "$app"
if [[ "$mode" != --build ]]; then /usr/bin/open -n "$app"; fi
if [[ "$mode" == --verify ]]; then sleep 1; pgrep -x openskydive; fi
