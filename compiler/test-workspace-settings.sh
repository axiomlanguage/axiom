#!/usr/bin/env bash
# A root configuration is found by the command itself. Only the user
# document is supplied on the command line, as in test-workspace.sh.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-workspace-settings.XXXXXXXX")
export TMPDIR="$dir"
checks=0

run_settings() {
    local want=$1 root=$2 actual=0
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" workspace "$dir/$root" app.ax > "$dir/output" || actual=$?
    if [[ $actual != "$want" ]]; then
        head -n 20 "$dir/output" >&2
        echo "$root expected status $want and got $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

require_output() {
    grep -Fq "$1" "$dir/output" || {
        head -n 20 "$dir/output" >&2
        echo "Expected $1" >&2
        exit 1
    }
}

expect_errors() {
    grep -Fxq "settings errors $1" "$dir/output" || {
        head -n 20 "$dir/output" >&2
        echo "Expected $1 settings errors" >&2
        exit 1
    }
}

mkdir "$dir"/{roles,cases,values,language,alias,scope,imports,unset}
cat > "$dir/roles/axiom.axiom" <<'AX'
Surface = {braces, indent, lines}
Case = {PascalCase, camelCase, snake_case, UPPER_CASE}
Axiom {
    surface: Surface = lines
    stored = braces
    language = de
    notation = en
    names {
        set: Case = PascalCase
        member: Case = snake_case
        function: Case = camelCase
        field: Case = snake_case
        value: Case = UPPER_CASE
        structure: Case = PascalCase
    }
}
AX
cat > "$dir/roles/app.ax" <<'AX'
Tone = {plain, veryLoud, true, false, null, "quoted Member"}
receipt { totalCost: Natural }
Save: Receipt -> Tone
module shop { Order }
taxRate: Natural = 10
"Build output"
AX
run_settings 1 roles
expect_errors 6
require_output 'name-case member veryLoud expected snake_case'
require_output 'name-case set receipt expected PascalCase'
require_output 'name-case field totalCost expected snake_case'
require_output 'name-case function Save expected camelCase'
require_output 'name-case structure shop expected PascalCase'
require_output 'name-case value taxRate expected UPPER_CASE'

# The settings declarations are exempt from the rules that they install.
# An imported library is exempt too. A name may contain uncased letters.
printf 'Axiom { names { function = UPPER_CASE } }\n' > "$dir/roles/axiom.ax"
cat > "$dir/roles/app.ax" <<'AX'
import { Button } from "axiom:ui"
Tone = {plain, very_loud2}
Größe { größe: Natural }
save2: Größe → Tone
project Shop {
    config { field2_name: Integer }
    "unrestricted quoted name"
}
TAX_RATE: Natural = 10
Button ADD { press { tax_rate = 1 } }
Σύνολο = {τιμή_α, τιμή_Ⅷ}
𐐀z
A猫
AX
run_settings 0 roles
expect_errors 0
if grep -Fq 'name-case-open' "$dir/output"; then exit 1; fi
cat > "$dir/roles/app.ax" <<'AX'
猫
Σύνολο = {τιμή_α, τιμή_Β}
𐐀z
// the and 猫 犬
AX
run_settings 1 roles
expect_errors 2
require_output 'name-case set 猫 expected PascalCase'
require_output 'name-case member τιμή_Β expected snake_case'
require_output 'language reads as en, expected de'
if grep -Fq 'name-case-open' "$dir/output"; then exit 1; fi

cat > "$dir/cases/axiom.ax" <<'AX'
config Axiom {
    surface = indent
    stored = lines
    notation = signs
    names { set = PascalCase, member = snake_case, value = UPPER_CASE }
}
AX
cat > "$dir/cases/app.ax" <<'AX'
Order_Desk
Tone = {good, good2, bad__word, trailing_, _leading, loUd}
Range = -5..10
Alias = Tone
subset = (Alias & Tone) | {extra}
OPEN_COUNT: Integer = 1
Open_COUNT: Integer = 1
A__B: Integer = 1
AX
run_settings 1 cases
expect_errors 8
for name in Order_Desk bad__word trailing_ _leading loUd subset Open_COUNT A__B; do
    require_output " $name expected "
done

cat > "$dir/values/axiom.ax" <<'AX'
Axiom {
    surface = tabs
    stored = invalid
    language = "de"
    notation = fr
    colour = red
    names { set = kebab, thing = camelCase, value = camelCase }
}
AX
printf 'wrongSet\nWrongValue: Integer = 1\n' > "$dir/values/app.ax"
run_settings 1 values
expect_errors 6
for field in surface stored language notation names.set; do
    require_output "settings-value $field"
done
require_output 'settings-unknown colour'
require_output 'settings-unknown names.thing'
require_output 'name-case value WrongValue expected camelCase'

cat > "$dir/language/axiom.axiom" <<'AX'
Axiom { language = de }
AX
cat > "$dir/language/app.ax" <<'AX'
// The shop takes an order and
// gives it to the kitchen.

// Der Laden nimmt eine Bestellung an und gibt sie der Küche.
module Shop {
    doc "What the shop does is not a secret of the kitchen."
    doc "Was der Laden tut, ist kein Geheimnis der Küche."
    todo "Say how the order is paid and by whom."
}
name = "// The text of a value is not for a reader of the file."
doc "The shop"
doc "the and der die"
AX
run_settings 0 language
expect_errors 0
[[ $(grep -Fc 'language reads as en, expected de' "$dir/output") == 3 ]]
printf 'Axiom { language = en }\n' > "$dir/language/axiom.axiom"
printf '/* FÜR alle Menschen ÜBER vierzig */\n' > "$dir/language/app.ax"
run_settings 0 language
expect_errors 0
require_output 'language reads as de, expected en'
cat > "$dir/language/app.ax" <<'AX'
// der die 猫犬

// 猫 犬 DER DIE

// Kann der 猫 犬

// der die the and

// der猫 die 犬 ist猫
AX
run_settings 0 language
expect_errors 0
[[ $(grep -Fc 'language reads as de, expected en' "$dir/output") == 2 ]]

printf 'Axiom { names { type = PascalCase } }\n' > "$dir/alias/axiom.ax"
printf 'small\n' > "$dir/alias/app.ax"
run_settings 1 alias
expect_errors 1
require_output 'settings-unknown names.type'
require_output 'name-case set small expected PascalCase'

# Scope classification uses the referenced type. Only event handlers are
# functions. Operators on shape values do not turn the field into a set.
cat > "$dir/scope/axiom.ax" <<'AX'
Axiom { names { set = PascalCase, function = camelCase, field = camelCase } }
AX
cat > "$dir/scope/app.ax" <<'AX'
Control { Click: Event }
Control C { Click { amount = 3 } }
Icon compass {
    shape = (frame & disk) \ hole | needle
    Rect frame
    Disk disk
    Circle hole
    Arrow needle
}
AX
run_settings 1 scope
expect_errors 2
require_output 'name-case function Click expected camelCase'
require_output 'name-case field Click expected camelCase'

printf 'Axiom { names { set = PascalCase } }\n' > "$dir/imports/axiom.ax"
printf 'import { bad } from "./dependency.ax"\n' > "$dir/imports/app.ax"
printf 'bad = {plain}\n' > "$dir/imports/dependency.ax"
run_settings 1 imports
expect_errors 1
require_output 'dependency.ax:0  name-case set bad expected PascalCase'

printf 'lower\n' > "$dir/unset/app.ax"
run_settings 0 unset
printf 'Axiom = 1\nOther { Axiom { names { set = PascalCase } } }\n' > "$dir/unset/axiom.ax"
run_settings 0 unset
printf '@draft\nAxiom { names { set = PascalCase } }\n' > "$dir/unset/axiom.ax"
run_settings 0 unset
echo "$checks workspace settings checks passed"
