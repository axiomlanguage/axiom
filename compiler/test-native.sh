#!/usr/bin/env bash
# Native checks from a completed build. Pass a task-owned disk directory.
set -euo pipefail
if [[ $# != 2 || ! -x $1/axiomc || ! -d $2 ]]; then
    echo "usage: $0 build-directory scratch-directory" >&2
    exit 2
fi
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) host=1 ;;
    Linux-aarch64) host=2 ;;
    Darwin-x86_64) host=3 ;;
    Darwin-arm64) host=4 ;;
    *) echo "Unsupported test host" >&2; exit 2 ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
for suite in test test-contracts test-lists test-wide test-records test-text test-text-contracts test-tagged test-open test-scopes test-languages test-inline-unions test-choices test-choice-subsets test-imports test-role test-pictures test-target-states test-model test-sequences test-record-values test-join test-lifetime test-gen test-float test-grid test-solver test-units test-unions test-set-code test-fractions test-editor test-project test-named-records test-reliability test-workspace-io; do
    "$here/$suite.sh" "$1/axiomc" "$host" "$2"
done
case "$host" in
    1) "$here/test-elf.sh" "$1/axiomc" x86_64 "$2" ;;
    2) "$here/test-elf.sh" "$1/axiomc" aarch64 "$2" ;;
esac
"$here/test-workspace.sh" "$1/axiomc" "$2"
"$here/test-workspace-report.sh" "$1/axiomc" "$2"
"$here/test-instances.sh" "$1/axiomc" "$2"
"$here/test-deltas.sh" "$1/axiomc" "$2"
"$here/test-svg.sh" "$1/axiomc" "$2"
"$here/test-render.sh" "$1/axiomc" "$2"
"$here/test-words.sh" "$1/axiomc" "$2"
"$here/test-components.sh" "$1/axiomc" "$2"
"$here/test-flow.sh" "$1/axiomc" "$2"
"$here/test-signatures.sh" "$1/axiomc" "$2"
"$here/test-typescript.sh" "$1/axiomc" "$2"
"$here/test-cpp.sh" "$1/axiomc" "$2"
"$here/test-rust.sh" "$1/axiomc" "$2"
"$here/test-artifacts.sh" "$1/axiomc" "$2"
"$here/test-distribution.sh" "$1/axiomc" "$2"
"$here/test-structural-room.sh" "$1/axiomc" "$2"
"$here/test-workspace-settings.sh" "$1/axiomc" "$2"
"$here/test-filenames.sh" "$1/axiomc" "$2"
"$here/test-workspace-words.sh" "$1/axiomc" "$2"
"$here/test-indent.sh" "$1/axiomc" "$2"
"$here/test-view.sh" "$1/axiomc" "$2"
"$here/test-value-sets.sh" "$1/axiomc" "$2"
"$here/test-pattern-values.sh" "$1/axiomc" "$2"
"$here/test-self-views.sh" "$1/axiomc" "$2"
"$here/test-library.sh" "$1/axiomc" "$2"
"$here/test-input.sh" "$1/axiomc" "$2"
"$here/test-packed.sh" "$1/axiomc" "$2"
"$here/test-long-offsets.sh" "$1/axiomc" "$2"
"$here/test-verify.sh" "$1/axiomc" "$1/compiler.ax" "$2"
pack=$(mktemp -d "$2/axiom-stream.XXXXXXXX")
node "$here/test-pack.mjs" "$1/axiomc" "$1/compiler.ax" "$pack"
"$1/axiomc" compile "$pack/small.ax" > "$pack/small.s"
"${CC:-cc}" "$pack/small.s" -o "$pack/small"
{ printf '%s' "$host"; cat "$pack/extended.ax"; } | "$pack/small" > "$pack/extended.s"
"${CC:-cc}" "$pack/extended.s" -o "$pack/extended"
"$1/axiomc" compile --project "$here" stream-entry.ax > "$pack/project.s"
"${CC:-cc}" "$pack/project.s" -o "$pack/project"
for program in extended project; do
    { printf '%s' "$host"; cat "$1/compiler.ax"; } | "$pack/$program" | cmp - "$1/axiomc.s"
    status=0
    "$pack/$program" check </dev/null > "$pack/out" || status=$?
    [[ $status == 2 && ! -s $pack/out ]]
    status=0
    printf '0' | "$pack/$program" > "$pack/out" || status=$?
    [[ $status == 2 && ! -s $pack/out ]]
done
echo "Reduced and project stream entries reproduced the complete assembly and rejected invalid requests."
"$here/test-bootstrap.sh" "$1" "$2"
"$here/test-seed.sh" "$1/axiomc" "$2"
node "$here/test-wasm.mjs" "$1/axiomc"
"$here/test-format.sh" "$1/axiomc" "$2"
"$here/test-outline.sh" "$1/axiomc" "$2"
"$here/test-modules.sh" "$1/axiomc" "$2"
