#!/bin/zsh
# Builds Isla in Release, installs it in /Applications (or ~/Applications) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
mkdir -p build
# Isla/Personal (git-ignored) holds private extras such as the classic mascots.
extra=()
[[ -d Isla/Personal ]] && extra=(SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) PERSONAL_MASCOTS')
# A failed build leaves the previous Isla.app in place, so check xcodebuild itself.
if ! xcodebuild -project Isla.xcodeproj -scheme Isla -configuration Release -derivedDataPath build/dd build "${extra[@]}" > build/last-build.log 2>&1; then
    grep -E "error:" build/last-build.log | sort -u
    echo "La compilación falló; Isla no se tocó"
    exit 1
fi
app="build/dd/Build/Products/Release/Isla.app"
target="/Applications"
[[ -w "$target" ]] || target="$HOME/Applications"
mkdir -p "$target"
pkill -x Isla 2>/dev/null || true
rm -rf "$target/Isla.app"
cp -R "$app" "$target/Isla.app"
codesign --force --deep --sign - "$target/Isla.app" >/dev/null
open "$target/Isla.app"
echo "Isla instalada en $target/Isla.app"
