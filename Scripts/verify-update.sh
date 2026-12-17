#!/bin/bash
# Install two distinct builds over each other in an isolated simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
checker="$PWD/Scripts/check-checkpoint.py"
root="$PWD/.build/check-update"
mkdir -p "$root"
work=$(mktemp -d "$root/run.XXXXXX")
cp -R Team.xcodeproj Team "$work/"
cd "$work"
device=$(xcrun simctl create "Team update check" com.apple.CoreSimulator.SimDeviceType.iPhone-17)
cleanup() {
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap cleanup EXIT
xcrun simctl boot "$device"
app=com.mirascope.team.experiment
build() {
  xcodebuild -quiet -project Team.xcodeproj -scheme Team -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$root/products" build
  xcrun simctl install "$device" "$root/products/Build/Products/Debug-iphonesimulator/Team.app"
}
capture() {
  local tag="$1"
  local dir
  dir=$(xcrun simctl get_app_container "$device" "$app" data)
  local file="$dir/Library/Application Support/team-journal.json"
  for attempt in {1..60}; do
    if [[ -f "$file" ]] && grep -q "$2" "$file"; then
      cp "$file" "$tag.json"
      sleep 1
      xcrun simctl io "$device" screenshot "$tag.png"
      return
    fi
    sleep 0.5
  done
  echo "No expected checkpoint for $tag" >&2
  exit 1
}
build
xcrun simctl bootstatus "$device" -b
xcrun simctl launch "$device" "$app" --seed-checkpoint
capture A queued
xcrun simctl terminate "$device" "$app"
sed -i '' 's/private let revision = "A"/private let revision = "B"/' Team/TeamApp.swift
build
xcrun simctl launch "$device" "$app"
capture B 'Restored in build B'
xcrun simctl terminate "$device" "$app"
xcrun simctl launch "$device" "$app"
capture reopened 'Restored in build B'
python3 "$checker" A.json B.json reopened.json
echo "Evidence: $work"
