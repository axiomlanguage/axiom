#!/usr/bin/env bash
# As in test-grid.sh, the compiler runs on the host. Only emitted programs
# run through AXIOM_RUNNER when cross-testing a target.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
case "$2" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-policy.XXXXXXXX")
export TMPDIR="$dir" LC_ALL=C
"$compiler" compile --target "$platform" --project "$repo/compiler" import-report.ax > "$dir/report.s" || {
    head -n 2 "$dir/report.s" >&2
    exit 1
}
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/report.s" -o "$dir/report"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/report" > "$dir/decisions"
# Pinned against the complete report independently accepted by
# CheckImportPolicy.lean. The same check is usable without Lean installed.
if command -v sha256sum >/dev/null; then
    digest=$(sha256sum < "$dir/decisions" | awk '{ print $1 }')
else
    digest=$(shasum -a 256 < "$dir/decisions" | awk '{ print $1 }')
fi
if [[ $digest != f34ec0fec423538249787642ef2b46379601fa59b2b8b90b55042dc9351cf803 ]]; then
    echo "Unexpected policy on $platform. Check $dir/decisions with proofs/CheckImportPolicy.lean" >&2
    exit 1
fi
echo "All 340 import decisions match on $platform. Report in $dir/decisions"
