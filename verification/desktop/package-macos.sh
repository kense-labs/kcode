#!/bin/bash
# Validate an existing artifact without replacing the installed application.
set -euo pipefail
dmg=${1:?Provide the path to a signed and stapled KCode DMG}
actual=$(shasum -a 256 "$dmg" | awk '{print $1}')
if [[ -f "$dmg.sha256" ]]; then
  expected=$(awk 'NR==1 {print $1}' "$dmg.sha256")
  [[ "$actual" == "$expected" ]] || { echo 'DMG checksum mismatch' >&2; exit 1; }
fi
echo "SHA-256 $actual"
hdiutil verify "$dmg" >/dev/null
codesign --verify --strict --verbose=2 "$dmg"
xcrun stapler validate "$dmg"
mount=$(mktemp -d /tmp/kcode-package.XXXXXX)
trap 'rmdir "$mount"' EXIT
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$dmg" >/dev/null
trap 'hdiutil detach "$mount" >/dev/null 2>&1 || { sleep 3; hdiutil detach "$mount" >/dev/null 2>&1 || hdiutil detach -force "$mount" >/dev/null 2>&1 || true; }; rmdir "$mount" 2>/dev/null || test ! -d "$mount"' EXIT
app="$mount/KCode.app"
# A staged app used for online testing must match both executables in the mounted image.
if [[ -n "${STAGED_APP:-}" ]]; then
  for exe in kcode "KCode Engine"; do
    cmp "$STAGED_APP/Contents/MacOS/$exe" "$app/Contents/MacOS/$exe"
  done
  cmp "$STAGED_APP/Contents/Resources/package-manifest.json" "$app/Contents/Resources/package-manifest.json"
  echo "Staged executables and resource manifest match the mounted DMG"
fi
plist="$app/Contents/Info.plist"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = com.kense.kcode
plutil -extract CFBundleShortVersionString raw "$plist"
codesign --verify --deep --strict --verbose=1 "$app"
spctl --assess --type execute --verbose=2 "$app"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
xcrun stapler validate "$app"
codesign --verify --strict -R '=identifier "com.kense.kcode" and anchor apple generic and certificate leaf[subject.OU] = "5L9P7TS6DM"' "$app"
test "$(readlink "$mount/Applications")" = /Applications
"$app/Contents/MacOS/kcode" --verify-package
"$app/Contents/MacOS/kcode" --version
"$app/Contents/MacOS/KCode Engine" --version
python3 "$(dirname "$0")/manifest.py" "$app/Contents/Resources" "${@:2}"
