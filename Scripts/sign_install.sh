#!/bin/zsh
# Ký bản build iOS bằng hồ sơ phát triển đã tạo (Personal Team) rồi cài lên iPhone.
#   Scripts/sign_install.sh [UDID]
set -e
cd "$(dirname "$0")/.."
UDID=00008110-001A3166369A201E
PROF=$(ls -t ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.mobileprovision | head -1)
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
[ -n "$IDENTITY" ] || { echo "✗ Không có chứng chỉ Apple Development"; exit 1; }

[[ "${1:-}" == "--no-build" ]] || Scripts/build_ios.sh

python3 - "$PROF" <<'PY'
import plistlib, subprocess, sys, os
raw = subprocess.run(["security", "cms", "-D", "-i", os.path.expanduser(sys.argv[1])], capture_output=True).stdout
d = plistlib.loads(raw)
keep = ("application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups", "get-task-allow")
open("build/ent.plist", "wb").write(plistlib.dumps({k: v for k, v in d["Entitlements"].items() if k in keep}))
PY

mkdir -p build/signed
rm -rf build/signed/DHUN.app.old
[ -d build/signed/DHUN.app ] && mv build/signed/DHUN.app build/signed/DHUN.app.old
cp -Rc build/ios/Payload/DHUN.app build/signed/DHUN.app
cp "$PROF" build/signed/DHUN.app/embedded.mobileprovision
codesign --force --sign "$IDENTITY" --entitlements build/ent.plist --timestamp=none --generate-entitlement-der build/signed/DHUN.app
echo "→ Cài lên iPhone $UDID…"
xcrun devicectl device install app --device "$UDID" build/signed/DHUN.app
