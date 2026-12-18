#!/usr/bin/env bash
# Validate the root settings as data. No external dictionary or files
# named by the system setting are required.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-workspace-words.XXXXXXXX")
export TMPDIR="$dir"
printf 'Demo = {active, idle}\n' > "$dir/app.ax"
checks=0

check_words() {
    local errors=$1 actual=0 expected=0
    if [[ $errors != 0 ]]; then expected=1; fi
    cat > "$dir/axiom.axiom"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" workspace "$dir" app.ax > "$dir/output" || actual=$?
    if [[ $actual != "$expected" ]] || ! grep -Fxq "settings errors $errors" "$dir/output"; then
        head -n 20 "$dir/output" >&2
        echo "Expected $errors settings errors in $dir/axiom.axiom" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

check_words 0 <<'AX'
config Axiom {
    spelling = on
    words = { Axiom, Reader2, "Größe", "Test Words" }
    system = {
        lib, "web/src", "build-cache", "Cargo.toml", ".cache"
    }
    signs {
        "->" = "nach"
        "|" = {"oder", or2, "ODer"}
        "&" = "sowohl"
        "!" = "Ändert_2"
    }
    notation = en
}
AX
grep -Fq 'open findings 0' "$dir/output"
for bad in '"lib"' '{"../up"}' '{"/lib"}' '{"lib/"}' '{""}' '{"a//b"}' \
           '{"web/../src"}' '{"./src"}' '{42}' '{"lib", ["other"]}'; do
    printf 'Axiom { system = %s }\n' "$bad" > "$dir/case"
    check_words 1 < "$dir/case"
    grep -Fq 'settings-value system' "$dir/output"
done
for bad in '"words"' '{valid, 0}' '{valid, other + more}' '{valid, {nested}}'; do
    printf 'Axiom { words = %s }\n' "$bad" > "$dir/case"
    check_words 1 < "$dir/case"
    grep -Fq 'settings-value words' "$dir/output"
done

# Every shipped word may name its own sign. A different sign cannot
# take any of them even when notation follows signs in source order.
check_words 0 <<'AX'
Axiom {
    signs {
        "|" = "union", "&" = "intersect", "\\" = "without"
        "->" = "to", "!" = "does", "=>" = "gives", ".." = "through"
        "+" = "plus", "-" = "minus", "*" = "times", "/" = "over"
        "%" = "mod", "==" = "is", "!=" = "isnt"
        "<" = "below", "<=" = "upto", ">" = "above", ">=" = "atleast"
    }
    notation = en
}
AX
grep -Fq 'open findings 0' "$dir/output"
check_words 18 <<'AX'
Axiom {
    signs {
        "+" = {
            union, intersect, without, to, does, gives, through, minus,
            times, over, mod, is, isnt, below, upto, above, atleast
        }
        "-" = "plus"
    }
    notation = en
}
AX
[[ $(grep -Fc 'notation-twice' "$dir/output") == 18 ]]

# Without English notation there are no reserved words. A quoted
# singleton retains its case. Sets normalize their items to lowercase.
check_words 0 <<'AX'
Axiom {
    notation = signs
    signs { "-" = "plus", "+" = "PLUS", "/" = "union" }
}
AX
check_words 2 <<'AX'
Axiom {
    signs {
        "->" = "nach"
        "|" = {"NACH", "ÜBER"}
        "-" = "über"
    }
}
AX
[[ $(grep -Fc 'notation-twice' "$dir/output") == 2 ]]
check_words 7 <<'AX'
Axiom {
    signs {
        "(" = "open"
        ":" = "colon"
        "+" = "two words"
        "-" = ""
        "|" = "_bad"
        "*" = { "3d", valid }
        "/" = bare
        "%" = "valid"
    }
}
AX
[[ $(grep -Fc 'settings-value signs unknown sign' "$dir/output") == 2 ]]
if grep -Fq 'notation-twice' "$dir/output"; then
    echo 'An invalid declaration registered one of its words' >&2
    exit 1
fi

# Both deliberately have hash 379. A collision must still compare
# spelling. Exact words preserve case. Members of a list use lowercase.
check_words 0 <<'AX'
Axiom { signs { "+" = "alias41", "-" = "alias800", "!" = "動作" } }
AX
if grep -Fq 'settings-open' "$dir/output"; then exit 1; fi
check_words 1 <<'AX'
Axiom { signs { "+" = "動作", "-" = "動作" } }
AX
grep -Fq 'notation-twice "動作"' "$dir/output"
check_words 0 <<'AX'
Axiom { signs { "+" = "Δ", "-" = "δ", "*" = "İ" } }
AX
check_words 4 <<'AX'
Axiom {
    signs {
        "+" = { "ΟΣ", "ΟΣΑ", "𐐀", "ẞ" }
        "-" = { "ος", "οσα", "𐐨", "ß" }
    }
}
AX
[[ $(grep -Fc 'notation-twice' "$dir/output") == 4 ]]
check_words 2 <<'AX'
Axiom { signs { "+" = {"ok", "İ"}, "-" = "ok", "*" = "猫🌱" } }
AX
if grep -Fq 'notation-twice' "$dir/output"; then exit 1; fi
check_words 1 <<'AX'
Axiom { signs { "+" = "alias41", "-" = "alias800", "!" = "alias800" } }
AX
grep -Fq 'notation-twice "alias800"' "$dir/output"
echo "$checks workspace word and sign checks passed"
