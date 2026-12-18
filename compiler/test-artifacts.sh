#!/usr/bin/env bash
# Build the editor outputs in a tree that has never contained their bytes.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 axiomc scratch-directory" >&2
    exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$(cd "$2" && pwd)/axiom-products.XXXXXXXX")
src="$dir/only sources"
out="$dir/new tree"
for folder in compiler crates/axiom-cli/src src src/pages src/settings web web/src; do
    mkdir -p "$src/$folder"
    cp "$root/$folder/"*.axiom "$src/$folder/"
done
cp "$root/compiler/"*.ax "$root/compiler/generate-artifacts.sh" "$src/compiler/"
generate="$src/compiler/generate-artifacts.sh"
"$generate" "$1" "$out"
count=0
while IFS= read -r -d '' file; do
    relative=${file#"$out/"}
    cmp "$file" "$root/$relative"
    count=$((count + 1))
done < <(find "$out" -type f -print0)
[[ $count == 140 ]]

# A renamed plugin must propagate to both registries and the listing.
(
    compiler=$1
    case "$compiler" in /*) ;; */*) compiler="$PWD/$compiler" ;; esac
    case ${AXIOM_RUNNER:-} in /*) ;; */*) AXIOM_RUNNER="$PWD/$AXIOM_RUNNER" ;; esac
    cd "$src"
    sed -e 's/identifier = "axiom"/identifier = "demo"/' -e 's/owner = "[^"]*"/owner = "Example"/' \
        src/settings/plugin.axiom > src/settings/renamed.axiom
    for format in AgentPlugin ClaudePlugin Marketplace; do
        ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" render --project src/settings renamed.axiom settings --to renamed.axiom "$format" > "$dir/$format"
        grep -Fq '"name": "demo"' "$dir/$format"
        grep -Fq '"name": "Example"' "$dir/$format"
        if [[ $format == Marketplace ]]; then
            [[ $(grep -Fc '"name": "demo"' "$dir/$format") == 2 ]]
        else
            grep -Fq '"repository": "https://github.com/Example/demo"' "$dir/$format"
        fi
    done
)

reject() {
    if "$generate" "$1" "$2" > "$dir/error" 2>&1; then
        echo "Unexpected generation into $2" >&2
        exit 1
    fi
    grep -Fq "$3" "$dir/error" || { cat "$dir/error" >&2; exit 1; }
}
printf 'existing\n' > "$out/web/index.html"
reject "$1" "$out" "Output already exists"
printf 'existing\n' | cmp - "$out/web/index.html"

# A missing input in the last step must not leave a partial result.
mv "$src/web/features.axiom" "$dir/saved"
reject "$1" "$dir/failed" "Could not generate web/features.html"
mv "$dir/saved" "$src/web/features.axiom"
spec="$src/compiler/artifacts.axiom"
sed 's/"diagnostic_policy"/"import_policy"/' "$root/compiler/artifacts.axiom" > "$spec"
reject "$1" "$dir/failed" "Duplicate output"
sed 's/"import_policy"/"..\/outside"/' "$root/compiler/artifacts.axiom" > "$spec"
reject "$1" "$dir/failed" "Invalid artifact path"
sed 's|"README.md"|"docs/../README.md"|' "$root/compiler/artifacts.axiom" > "$spec"
reject "$1" "$dir/failed" "Invalid artifact path"
sed 's|".gitignore"|"../.gitignore"|' "$root/compiler/artifacts.axiom" > "$spec"
reject "$1" "$dir/failed" "Invalid artifact path"
[[ ! -e "$dir/failed" ]]
echo "Rebuilt $count files from Axiom alone. Existing files and failed builds stayed isolated."
