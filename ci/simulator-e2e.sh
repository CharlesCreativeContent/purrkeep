#!/bin/bash
# Runs the whole app in a simulator against a real helper, then checks the backed-up files byte for byte.
# Usage: ci/simulator-e2e.sh <output folder>
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:?output folder}
mkdir -p "$out/shots" "$out/backup"
out=$(cd "$out" && pwd)

(cd helper && go build -o "$out/purrkeep-helper" .)
"$out/purrkeep-helper" -dir "$out/backup" -config "$out/config" -no-browser > "$out/helper.log" 2>&1 &
helper=$!
trap 'kill $helper 2>/dev/null || true' EXIT
for _ in $(seq 20); do grep -q 'Pairing link' "$out/helper.log" && break; sleep 0.5; done
link=$(sed -n 's/^Pairing link: //p' "$out/helper.log")
[ -n "$link" ] || { cat "$out/helper.log"; exit 1; }

# The app gets the numeric addresses only, because iOS treats those and ".local" names separately and
# many home networks don't pass ".local" names on. The plain name keeps the screenshots presentable.
app_link=$(python3 - "$link" <<'PY'
import sys, urllib.parse as u
base, query = sys.argv[1].split("?")
q = dict(u.parse_qsl(query))
q["h"] = ",".join(h for h in q["h"].split(",") if not h.endswith(".local"))
q["n"] = "My Mac"
assert q["h"], "this machine has no private address"
print(base + "?" + u.urlencode(q, quote_via=u.quote))
PY
)

PURRKEEP_PAIR=$link swift test --package-path Packages/PurrKeepCore &
core=$!

runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and "iOS" in r["name"]][-1])')
type=$(xcrun simctl list runtimes -j | python3 -c '
import json, re, sys
r = [r for r in json.load(sys.stdin)["runtimes"] if r["identifier"] == sys.argv[1]][0]
phones = [t for t in r["supportedDeviceTypes"] if re.fullmatch(r"iPhone \d+ Pro Max", t["name"])]
print(max(phones, key=lambda t: int(t["name"].split()[1]))["identifier"])' "$runtime")
echo "Simulator: $type on $runtime"
device=$(xcrun simctl create PurrKeepTest "$type" "$runtime")
trap 'kill $helper 2>/dev/null || true; xcrun simctl delete "$device" >/dev/null 2>&1 || true' EXIT
xcrun simctl boot "$device"

build() { xcodebuild "$1" -project App/PurrKeep.xcodeproj -scheme PurrKeep -destination "id=$device" \
  -derivedDataPath "$out/derived" -parallel-testing-enabled NO "${@:2}"; }
build build-for-testing -quiet
wait $core

xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100
xcrun simctl addmedia "$device" ci/media/*

rm -rf "$out/result.xcresult"
TEST_RUNNER_PURRKEEP_PAIR=$app_link TEST_RUNNER_SHOTS_DIR="$out/shots" \
  build test-without-building -resultBundlePath "$out/result.xcresult"

# App Store Connect takes these as they are: 6.9-inch size, no transparency.
for shot in "$out"/shots/*.png; do sips -s format jpeg -s formatOptions best "$shot" --out "${shot%.png}.jpg" >/dev/null; done

echo "Backed-up files:"
(cd "$out/backup" && find . -type f)
# The five shots in the two groups must be on the "computer" exactly as they were added.
(cd "$out/backup" && find . -type f -exec shasum -a 256 {} + | cut -d' ' -f1) > "$out/hashes"
for f in cat1.jpg cat2.jpg cat3.jpg nap1.jpg nap2.mp4; do
  grep -q "$(shasum -a 256 "ci/media/$f" | cut -d' ' -f1)" "$out/hashes" || { echo "$f was not backed up intact"; exit 1; }
done
echo "Every removed shot is intact in the backup."
