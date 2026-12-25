#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
INSTALLED="/Applications/AutoSwitcher.app"
BUNDLE_ID="com.autoswitcher.app"
FORCE=0

for arg in "$@"; do
    case "$arg" in
        --force|-f) FORCE=1 ;;
    esac
done

# ---------- 0. Refuse to overwrite a working install silently --------
if [[ -d "$INSTALLED" && "$FORCE" -ne 1 ]]; then
    echo
    echo "==> AutoSwitcher.app is already installed at:"
    echo "    $INSTALLED"
    echo
    echo "Use ./install.sh --force to replace it."
    exit 1
fi
cd "$HERE"
./build.sh release
codesign --verify --deep --strict "$HERE/AutoSwitcher.app"
stage="$(mktemp -d /Applications/.autoswitcher.XXXXXX)"
ditto "$HERE/AutoSwitcher.app" "$stage/AutoSwitcher.app"
xattr -cr "$stage/AutoSwitcher.app"
codesign --verify --deep --strict "$stage/AutoSwitcher.app"
if [[ -d "$INSTALLED" ]]; then
    osascript -e 'tell application id "com.autoswitcher.app" to quit'
    mv "$INSTALLED" "$stage/previous.app"
fi
if ! mv "$stage/AutoSwitcher.app" "$INSTALLED" || ! open "$INSTALLED"; then
    if [[ -d "$stage/previous.app" ]]; then
        if [[ -d "$INSTALLED" ]]; then mv "$INSTALLED" "$stage/failed.app"; fi
        mv "$stage/previous.app" "$INSTALLED"
        open "$INSTALLED"
    fi
    exit 1
fi
echo "Installed. Backup directory: $stage"
