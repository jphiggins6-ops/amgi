#!/usr/bin/env bash
# Remembers your Xcode signing team for every target, so it survives
# `xcodegen generate`: reads the team already picked in the project (or takes
# one as an argument), writes AmgiApp/Signing.local.xcconfig, and regenerates
# the project.
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../AmgiApp" && pwd)"
PROJECT="$APP_DIR/AmgiApp.xcodeproj/project.pbxproj"
LOCAL="$APP_DIR/Signing.local.xcconfig"

if pgrep -x Xcode >/dev/null 2>&1; then
    echo "Quit Xcode first (⌘Q), then run this again." >&2
    exit 1
fi

team="${1:-}"
if [[ -z "$team" && -f "$PROJECT" ]]; then
    # The one most targets use, should there be several.
    team="$(sed -nE 's/.*DEVELOPMENT_TEAM.* = "?([A-Z0-9]{10})"?;.*/\1/p' "$PROJECT" \
        | sort | uniq -c | sort -rn | awk 'NR == 1 { print $2 }')"
fi
if [[ -n "$team" ]]; then
    if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
        echo "\"$team\" isn't a team ID: those are 10 capital letters and digits." >&2
        exit 1
    fi
    echo "DEVELOPMENT_TEAM = $team" > "$LOCAL"
elif [[ ! -f "$LOCAL" ]]; then
    echo "No team found. Pick your team for AmgiApp in Xcode's Signing & Capabilities, quit Xcode, and run this again." >&2
    exit 1
fi

cd "$APP_DIR"
xcodegen generate
echo "Done: every target now signs with your team. Open AmgiApp.xcodeproj and press ▶."
