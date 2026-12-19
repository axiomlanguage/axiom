#!/usr/bin/env bash
# Rebuild the entire compiler after translating its own units. This also
# catches new names that would become operators in the English notation.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
here=$(cd "$(dirname "$0")" && pwd)
d=$(mktemp -d "$2/axiom-self-views.XXXXXXXX")
export TMPDIR="$d"
run() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
units=()
while IFS= read -r unit; do
    units+=("$here/$unit")
done < "$here/units.txt"
run compile --units "${units[@]}" > "$d/original.s"
for form in lines indent compact; do
    mkdir "$d/$form" "$d/$form-restored"
    restored=()
    for source in "${units[@]}"; do
        name=${source##*/}
        words="$d/$form/$name"
        signs="$d/$form-restored/$name"
        run view "$source" --as "$form" --notation en > "$words"
        run view "$words" --from "$form" --from-notation en --notation signs > "$signs"
        cmp "$source" "$signs"
        restored+=("$signs")
    done
    run compile --units "${restored[@]}" > "$d/$form.s"
    cmp "$d/original.s" "$d/$form.s"
    echo "${#units[@]} compiler units restored from $form in English and identical assembly produced"
done

# Compile the short sources themselves. Restoring files first would miss
# errors in project settings, import resolution or compact expansion.
printf 'Axiom { stored = compact, notation = en }\n' > "$d/compact/axiom.axiom"
for mode in native wasm32; do
    args=(compile)
    if [[ $mode == wasm32 ]]; then args+=(--target wasm32); fi
    run "${args[@]}" --project "$here" statements.ax > "$d/$mode"
    run "${args[@]}" --project "$here/.." compiler/statements.ax | cmp - "$d/$mode"
    run "${args[@]}" --project "$d/compact" statements.ax | cmp - "$d/$mode"
done
echo "The compact English project reproduced native assembly and WebAssembly."
