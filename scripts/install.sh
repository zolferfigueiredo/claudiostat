#!/bin/bash
# Builds ClaudioStat with build.sh, installs it in /Applications (Launch at login needs it there) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."

# The Developer ID signs when it's here, so macOS sees the same app as the release.
SIGN_ID=${SIGN_ID-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sed -n 1p)}
SIGN_ID="$SIGN_ID" ./scripts/build.sh

# Only now, so a failed build leaves the running copy alone. -U: another user's copy is theirs, and can't be quit from here.
pkill -ix -U "$(id -u)" claudiostat || true
while pgrep -ix -U "$(id -u)" claudiostat >/dev/null; do sleep 0.2; done
rm -rf "/Applications/ClaudioStat.app"
ditto "dist/dmg/ClaudioStat.app" "/Applications/ClaudioStat.app"
open "/Applications/ClaudioStat.app"
echo "ClaudioStat installed and running"
