#!/bin/bash
# Read a single test file from the signed app. Keep previous evidence immutable.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/test-identity.sh
device="${1:?Supply the physical iPhone UDID}"
stage="${2:?Choose A, B or reopened}"
[[ $device =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ ]] || exit 2
base="$PWD/.build/$build_folder-checkpoints"
mkdir -p "$base"
case "$stage" in
    A) work=$(mktemp -d "$base/run.XXXXXX"); previous=() ;;
    B|reopened)
        run="${3:?Pass the run name printed when capturing A}"
        [[ $run =~ ^run\.[[:alnum:]]{6}$ ]] || exit 2
        work="$base/$run"
        previous=("$work/A.json")
        if [[ $stage == reopened ]]; then previous+=("$work/B.json"); fi
        ;;
    *) exit 2 ;;
esac
[[ ! -e "$work/$stage.json" ]] || { echo "Already captured $stage." >&2; exit 1; }
sample=$(mktemp -d "$work/sample.XXXXXX")
xcrun devicectl device copy from --device "$device" --timeout 20 \
    --domain-type appDataContainer --domain-identifier "$app_prefix.experiment" \
    --source "Library/Application Support/team-journal.json" --destination "$sample/journal.json"
python3 Scripts/check-checkpoint.py ${previous[@]+"${previous[@]}"} "$sample/journal.json"
mv -n "$sample/journal.json" "$work/$stage.json"
rmdir "$sample"
echo "Evidence in $work"
