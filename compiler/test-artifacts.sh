#!/usr/bin/env bash
# Build the editor outputs in a tree that has never contained their bytes.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 axiomc scratch-directory" >&2
    exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-products.XXXXXXXX")
src="$dir/only sources"
out="$dir/new tree"
for folder in compiler crates/axiom-cli/src src web web/src; do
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
[[ $count == 25 ]]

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
[[ ! -e "$dir/failed" ]]
echo "Rebuilt $count files from Axiom alone. Existing files and failed builds stayed isolated."
