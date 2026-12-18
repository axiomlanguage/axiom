#!/usr/bin/env bash
# As in test-render.sh, execute only the compiler on the chosen host.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-words.XXXXXXXX")
export TMPDIR="$dir" LC_ALL=C
echo "Destination words in $dir"
checks=0
invoke() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
draw() {
    invoke render --project "$dir" "$@" > "$dir/actual" || { head -3 "$dir/actual" >&2; exit 1; }
    cmp "$dir/want" "$dir/actual"
    checks=$((checks + 1))
}
reject() {
    local command status
    for command in check render; do
        status=0
        invoke "$command" --project "$dir" "$1" > "$dir/error" || status=$?
        if [[ $status != 1 || $(wc -l < "$dir/error") -ne 1 ]] ||
           ! grep -Eq '^[^ ]+ axiomc [0-9]+:[0-9]+  .+' "$dir/error"; then
            echo "Expected one diagnostic for $command $1, got exit $status" >&2
            head -c 250 "$dir/error" >&2
            exit 1
        fi
    done
    checks=$((checks + 1))
}

# Select an original screen directly. Each selection still checks
# the whole document, including all other screens.
setup=crates/axiom-cli/src/setup.axiom
# The UI and SwiftUI destinations include literal SVG placeholders.
invoke check --project "$repo" lib/swiftui.axiom > "$dir/swiftui"
invoke check --project "$repo" lib/terminal.axiom > "$dir/library"
invoke check --project "$repo" "$setup" > "$dir/setup"
checks=$((checks + 3))
status=0
invoke render --project "$repo" "$setup" > "$dir/error" || status=$?
[[ $status == 1 && $(wc -l < "$dir/error") -eq 1 ]]
second=$(awk '/^Screen work / {print NR}' "$repo/$setup")
grep -Fq "$setup axiomc $second:13  Expected one structure" "$dir/error"
checks=$((checks + 1))
{
    printf '  \033[1maxiom setup\033[0m  \033[2m\033[0m\n \n'
    printf '  What should go on this machine?\033[0m\n \n'
    printf '    \033[32m[x]\033[0m axiom command\033[0m\n        \033[2m\033[0m\n'
    printf '  Includes the local editor at axiom.localhost:4872 when available.\033[0m\n'
    for item in 'Agent skill' 'VS Code extension'; do
        printf '    \033[32m[x]\033[0m %s\033[0m\n        \033[2m\033[0m\n' "$item"
    done
    printf '    \033[2m[-] Desktop app\033[0m\n        \033[2mnot published yet\033[0m\n \n'
    printf '  \033[0m\n \n  \033[2m↑↓ move · space take or leave · enter install · q quit\033[0m\n'
} > "$dir/want"
for screen in choose work done leave removing; do
    invoke render --project "$repo" "$setup" "$screen" > "$dir/auto"
    invoke render --project "$repo" "$setup" "$screen" --to axiom:terminal Terminal > "$dir/selected"
    cmp "$dir/auto" "$dir/selected"
    if [[ $screen == choose ]]; then cmp "$dir/selected" "$dir/want"; fi
    checks=$((checks + 1))
done
for args in 'unknown' 'choose --to axiom:terminal Html'; do
    status=0
    invoke render --project "$repo" "$setup" $args > "$dir/error" || status=$?
    [[ $status == 1 && $(wc -l < "$dir/error") -eq 1 ]]
    checks=$((checks + 1))
done

# Words may contain later words. User data, including dollar names
# and an escaped ESC, must never become a second template.
cat > "$dir/screen.ax" <<'AX'
import { Screen, Line, Note, Check, Task } from "axiom:terminal"
Screen sample {
    Line "\u001b[99m$dim" { tone = good }
    Note note { text = "€\u001B$red", tone = bad }
    Check next { label = "Next", mark = off, here = yes }
    Task status { label = "Done", progress = done }
}
AX
{
    printf '  \033[32m[99m$dim\033[0m\n'
    printf '  \033[31m€$red\033[0m\n'
    printf '  \033[1m›\033[0m [ ] Next\033[0m\n        \033[2m\033[0m\n'
    printf '  \033[32m✓\033[0m Done  \033[2m\033[0m\n'
} > "$dir/want"
draw screen.ax

# Field before set. Set names are local to one destination, and the
# first declared group providing a shared name wins.
cat > "$dir/template.ax" <<'AX'
Destination
Words
Code = {bold, dim, reset, title}
Tone = {loud, dim}
Page
Line { title: Text = "default", tone: Tone = loud }
Tag { text: Text }
Destination A {
    frame = "$bold$children$reset"
    Page = "$title[$children]"
    Line = "$bold$title:$tone$reset"
    Tag = "$fields"
    Field = "$dim$name=$value"
    Words Tone { loud = "$bold!", dim = "D" }
    Words Code { bold = "$dim+", reset = "R", title = "T", dim = "ignored" }
    Words text { "id" = "$literal" }
    Words escape { "&" = "&amp;" }
}
Destination B {
    Page = "$bold$children"
    Line = "$title"
    Tag = "$text"
    Words Code { bold = "B" }
}
Page root {
    Line "sample" {}
    Tag tag { text = "id" }
}
AX
printf 'D+T[D+default:D+!R\nDtext=$literal]R\n' > "$dir/want"
draw template.ax --to template.ax A
printf 'Bdefault\nid\n' > "$dir/want"
draw template.ax --to template.ax B

# Validate every declaration, including unused word maps. A field
# mapping is a consumer and does not publish its own words.
for change in \
    's/ignored/$missing/' \
    's/title = "T"/title = "$title"/' \
    's/dim = "D"/dim = "$bold"/' \
    's/Line = "$bold/Line = "$unknown/' \
    's/Line = "$bold/Line = "$id/' \
    's/Field = "$dim/Field = "$missing/' \
    's/frame = "$bold/frame = "$missing/' \
    's/Tag = "$text"/Tag = "$reset"/'; do
    sed "$change" "$dir/template.ax" > "$dir/bad.ax"
    reject bad.ax
done
for code in 001 001x 0000 D800; do
    sed "s/001b/$code/" "$dir/screen.ax" > "$dir/bad.ax"
    reject bad.ax
done

# Allow up to 32 consecutive references and reject the next one.
# A field supplied directly on an open structure takes precedence.
for depth in 32 33; do
    awk -v n="$depth" 'BEGIN {
        print "Destination\nWords\nPage"
        printf "Code = {"
        for (i = 1; i <= n; i++) printf "%sword%d", (i > 1 ? ", " : ""), i
        print "}"
        print "Destination Plain {"
        print "    Page = \"$word1 $word2\""
        print "    Words Code {"
        for (i = 1; i < n; i++) printf "        word%d = \"$word%d\"\n", i, i + 1
        printf "        word%d = \"\\u001Bok\"\n", n
        print "    }\n}"
        print "Page example { word2 = \"data\" }"
    }' > "$dir/depth.ax"
    if [[ $depth == 32 ]]; then
        printf '\033ok data\n' > "$dir/want"
        draw depth.ax
    else
        reject depth.ax
    fi
done
echo "Passed $checks destination word checks."
