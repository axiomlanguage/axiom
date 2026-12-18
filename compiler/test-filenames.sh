#!/usr/bin/env bash
# Exercise the filename checker through settings, not a separate matcher.
# The editor and compiler use the grammar in filename-pattern.ax.
set -euo pipefail
compiler=$1
dir=$(mktemp -d "$2/axiom-filenames.XXXXXXXX")
export TMPDIR="$dir"
mkdir "$dir/config"
checks=0
expect_pattern() {
    local kind=$1 pattern=$2 name=$3 status=0 expected=0
    case "$kind" in
        malformed|miss|partial) expected=1 ;;
    esac
    case "$kind" in
        legacy|partial) printf 'Axiom { files = "%s" }\n' "$pattern" ;;
        named) printf 'Allowed = regex"%s"\nAxiom { files = Allowed }\n' "$pattern" ;;
        *) printf 'Axiom { files = regex"%s" }\n' "$pattern" ;;
    esac > "$dir/axiom.axiom"
    printf 'x: Integer = 2\n' > "$dir/config/$name"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" workspace "$dir" "config/$name" > "$dir/output" || status=$?
    if [[ $status != "$expected" ]] || ! grep -qx "settings errors $expected" "$dir/output"; then
        echo "Unexpected match result for $kind $pattern $name" >&2
        head -5 "$dir/output" >&2
        exit 1
    fi
    case "$kind" in
        malformed) grep -Fq 'settings-value invalid or unsupported file pattern' "$dir/output" ;;
        open) grep -Fq 'file-name-open' "$dir/output" ;;
        miss|partial) grep -Fq 'file-name does not match' "$dir/output" ;;
        *) grep -Fq 'open findings 0' "$dir/output" ;;
    esac
    checks=$((checks + 1))
}

rule='^[a-z][a-z0-9-]*(\.(spec|plan|arch|config))?\.(axiom|ax)$'
for f in shop.axiom order-desk2.spec.axiom a.ax work.plan.ax; do
    expect_pattern named "$rule" "$f"
done
for f in Shop.axiom shop.Axiom shop..axiom 2shop.axiom; do
    expect_pattern miss "$rule" "$f"
done
expect_pattern legacy 'shop' my-shop.axiom
expect_pattern partial '^shop' my-shop.axiom
expect_pattern legacy '^my.*axiom$' my-shop.axiom
expect_pattern legacy '' anything.ax
expect_pattern miss 'shop' my-shop.axiom
expect_pattern match '\d{4}-\d{2}\.ax' 2026-12.ax
expect_pattern miss '\d{4}-\d{2}\.ax' 2026-123.ax
expect_pattern match 'a{2,}\.ax' aaaa.ax
expect_pattern miss 'a{2,3}\.ax' aaaa.ax
expect_pattern match '[^.]+\.ax' noDots.ax
expect_pattern miss '[^.]+\.ax' a.b.ax
expect_pattern match '[\w.-]+' a_b-c.d.ax
expect_pattern miss '\w+\.ax' 'Tür.ax'
expect_pattern miss '\d+\.ax' '٤٢.ax'
expect_pattern match '\D\W\.ax' '４猫.ax'
expect_pattern match 'a{b\.ax' 'a{b.ax'
expect_pattern match '(?:ab)+\.ax' ababab.ax
expect_pattern match 'grün\.ax' grün.ax
expect_pattern match 'gr.n\.ax' grün.ax
expect_pattern match '[α-ω]{2}\.ax' αβ.ax
expect_pattern match '[\d]+\s\W\S\.ax' '18 !a.ax'
expect_pattern match '(a|ab)*c\.ax' abac.ax
expect_pattern match '(a?)*b\.ax' b.ax
expect_pattern miss '(a?)+b\.ax' b.ax
expect_pattern match '(a|)b\.ax' b.ax
expect_pattern match 'a{0}b\.ax' b.ax
expect_pattern match '((ab){2}|ac){2}\.ax' ababac.ax
expect_pattern miss '((ab){2}|ac){2}\.ax' abaac.ax
expect_pattern open '^(a+)+$' 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab.ax'
for pattern in '(a' 'a)' '[a' '*a' 'a*?' '(?=a)' '(a)\1' '\b' 'a{3,2}' '[z-a]' 'a**' 'a{1001}' 'a{2,1001}' '[\W]' '^*' 'a?+'; do
    expect_pattern malformed "$pattern" sample.ax
done
# A valid nonmatch and a rejected pattern both return 1. Check the text
# to distinguish each exact last success from the very next rejection.
nodes=$(printf '%0699d' 0 | tr 0 a)
expect_pattern miss "$nodes" a.ax
expect_pattern malformed "${nodes}a" a.ax
scalars=$(printf '%0512d' 0 | sed 's/0/a{0}/g')
expect_pattern miss "$scalars" a.ax
expect_pattern malformed "${scalars}a" a.ax
nested='a\.ax'
for ((i=0; i<32; ++i)); do nested="($nested)"; done
expect_pattern match "$nested" a.ax
expect_pattern malformed "($nested)" a.ax
echo "$checks filename checks passed"
