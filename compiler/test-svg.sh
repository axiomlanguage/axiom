#!/usr/bin/env bash
# Standalone SVG cases captured from the Rust renderer in icon.rs.
# The checked-in example and generated fixtures need no reference binary.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-svg.XXXXXXXX")
dir=$(cd "$dir" && pwd)
export TMPDIR="$dir"
p="$dir/shapes"
mkdir "$p"
echo "SVG test files in $dir"
checks=0

render() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" svg "$@" > "$dir/actual" || {
        echo "Cannot render $*" >&2
        head -c 400 "$dir/actual" >&2
        exit 1
    }
    checks=$((checks + 1))
}
same() {
    local name=$1
    shift
    render "$@"
    diff -u "$dir/$name.svg" "$dir/actual"
}
reject() {
    local status=0
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" svg "$@" > "$dir/error" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/error") -ne 1 ]] ||
       ! grep -q '^svg: .' "$dir/error" || grep -Eq '<(svg|defs|g |mask |use |rect |circle |path )' "$dir/error"; then
        echo "Expected a single SVG diagnostic, exit 1 and no partial output for $*" >&2
        head -c 400 "$dir/error" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# The original compass exercises both mask colors and a final union.
cat > "$dir/icon.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><rect x="2" y="2" width="20" height="20" rx="3"/></g>
<g id="ax-s1"><circle cx="12" cy="12" r="11"/></g>
<mask id="ax-m2" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><use href="#ax-s1" fill="white"/></mask>
<g id="ax-s2"><g mask="url(#ax-m2)"><use href="#ax-s0"/></g></g>
<g id="ax-s3"><circle cx="12" cy="12" r="8"/></g>
<mask id="ax-m4" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><rect width="24" height="24" fill="white"/><use href="#ax-s3" fill="black"/></mask>
<g id="ax-s4"><g mask="url(#ax-m4)"><use href="#ax-s2"/></g></g>
<g id="ax-s5"><path d="M 16 7 L 14 14 L 8 17 L 10 10 Z"/></g>
<g id="ax-s6"><use href="#ax-s4"/><use href="#ax-s5"/></g>
</defs>
<g fill="#2685d7" fill-rule="nonzero"><use href="#ax-s6"/></g>
</svg>
SVG
same icon "$repo/examples/icon.axiom"
same icon - compass < "$repo/examples/icon.axiom"
same icon --project "$repo/examples" icon.axiom compass

cat > "$p/default.ax" <<'AX'
Icon plain {
    shape = corner
    Rect2 corner { width = 8, height = 4 }
}
AX
cat > "$dir/default.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><rect x="0" y="0" width="8" height="4" rx="0"/></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s0"/></g>
</svg>
SVG
same default "$p/default.ax"

# Explicit size, signed coordinates, an exact half-width radius and #RGB.
cat > "$p/rounded.ax" <<'AX'
Icon rounded {
    width = 1000000
    height = 15.50
    fill = "#aF0"
    shape = box | disc
    Rect2 box { x = -1000000, y = +2, width = 8, height = 9, radius = 4 }
    Circle2 disc { x = 3.50, y = -2.25, radius = 1.125 }
}
AX
cat > "$dir/rounded.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000000 15.5" width="1000000" height="15.5">
<defs>
<g id="ax-s0"><rect x="-1000000" y="2" width="8" height="9" rx="4"/></g>
<g id="ax-s1"><circle cx="3.5" cy="-2.25" r="1.125"/></g>
<g id="ax-s2"><use href="#ax-s0"/><use href="#ax-s1"/></g>
</defs>
<g fill="#aF0" fill-rule="nonzero"><use href="#ax-s2"/></g>
</svg>
SVG
same rounded "$p/rounded.ax"

# Preserve numeric spelling. Separate commands and coordinates with spaces.
cat > "$p/paths.ax" <<'AX'
Icon strokes {
    shape = contour
    Path2 contour { d = "  m1,2l3-4 h.25v-0.5 C1.,+2e-2 3 4.0 5 6s7,8 9 10 Q0 1 2 3 t4+5Z  " }
}
AX
cat > "$dir/paths.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><path d="m 1 2 l 3 -4 h .25 v -0.5 C 1. +2e-2 3 4.0 5 6 s 7 8 9 10 Q 0 1 2 3 t 4 +5 Z"/></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s0"/></g>
</svg>
SVG
same paths "$p/paths.ax"

# Intersection and difference associate to the left before union.
cat > "$p/ops.ax" <<'AX'
Icon layered {
    fill = "currentColor"
    shape = frame ∪ disk ∩ cap ∖ disk
    Circle2 disk { radius = 3 }
    Circle2 cap { radius = 4 }
    Rect2 frame { width = 8, height = 9 }
}
AX
cat > "$dir/ops.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><rect x="0" y="0" width="8" height="9" rx="0"/></g>
<g id="ax-s1"><circle cx="0" cy="0" r="3"/></g>
<g id="ax-s2"><circle cx="0" cy="0" r="4"/></g>
<mask id="ax-m3" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><use href="#ax-s2" fill="white"/></mask>
<g id="ax-s3"><g mask="url(#ax-m3)"><use href="#ax-s1"/></g></g>
<mask id="ax-m4" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><rect width="24" height="24" fill="white"/><use href="#ax-s1" fill="black"/></mask>
<g id="ax-s4"><g mask="url(#ax-m4)"><use href="#ax-s3"/></g></g>
<g id="ax-s5"><use href="#ax-s0"/><use href="#ax-s4"/></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s5"/></g>
</svg>
SVG
same ops "$p/ops.ax"
sed 's/frame ∪ disk ∩ cap ∖ disk/frame∪disk∩cap∖disk/' "$p/ops.ax" > "$p/adjacent.ax"
same ops "$p/adjacent.ax"

# Aliases share one declaration. Subtraction still needs a mask.
cat > "$p/dedup.ax" <<'AX'
Icon duplicate {
    shape = (copy | piece) & (piece | copy)
    copy = piece
    Circle2 piece { radius = 2 }
}
AX
cat > "$dir/dedup.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><circle cx="0" cy="0" r="2"/></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s0"/></g>
</svg>
SVG
same dedup "$p/dedup.ax"

cat > "$p/subtract.ax" <<'AX'
Icon zero {
    shape = piece \ piece
    Circle2 piece { radius = 2 }
}
AX
cat > "$dir/subtract.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><circle cx="0" cy="0" r="2"/></g>
<mask id="ax-m1" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><rect width="24" height="24" fill="white"/><use href="#ax-s0" fill="black"/></mask>
<g id="ax-s1"><g mask="url(#ax-m1)"><use href="#ax-s0"/></g></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s1"/></g>
</svg>
SVG
same subtract "$p/subtract.ax"

# Select one icon by its dotted path.
cat > "$p/multiple.ax" <<'AX'
namespace toolbar {
    Icon add {
        shape = piece
        Circle2 piece { radius = 2 }
    }
    Icon remove {
        shape = path
        Path2 path { d = 'M0 0' }
    }
}
AX
cat > "$dir/remove.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><path d="M 0 0"/></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s0"/></g>
</svg>
SVG
same dedup "$p/multiple.ax" toolbar.add
same remove - toolbar.remove < "$p/multiple.ax"
reject "$p/multiple.ax"
reject "$p/multiple.ax" add

# A named binding and a namespace can select the same shape exactly once.
cat > "$p/parts.ax" <<'AX'
namespace Shapes {
    Circle2 dot { x = 6, radius = 3 }
}
Rect2 frame { x = 2, width = 6, height = 5 }
AX

cat > "$p/imports.ax" <<'AX'
import { frame as border } from "./parts.ax"
import * as Parts from "./parts.ax"
Icon badge {
    shape = (border | Parts.frame) & Parts.Shapes.dot
}
AX
cat > "$dir/imports.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><rect x="2" y="0" width="6" height="5" rx="0"/></g>
<g id="ax-s1"><circle cx="6" cy="0" r="3"/></g>
<mask id="ax-m2" maskUnits="userSpaceOnUse" x="0" y="0" width="24" height="24"><use href="#ax-s1" fill="white"/></mask>
<g id="ax-s2"><g mask="url(#ax-m2)"><use href="#ax-s0"/></g></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s2"/></g>
</svg>
SVG
same imports --project "$p" imports.ax badge

# An imported expression resolves names in its own file.
cat > "$p/resolved.ax" <<'AX'
import { frame as bar } from "./parts.ax"
combo = bar | dot
Circle2 dot { x = 2, y = 3, radius = 1 }
AX

cat > "$p/root.ax" <<'AX'
import { combo } from "./resolved.ax"
Icon app {
    shape = combo | dot
    Circle2 dot { x = 12, y = 10, radius = 5 }
}
AX
cat > "$dir/root.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
<defs>
<g id="ax-s0"><rect x="2" y="0" width="6" height="5" rx="0"/></g>
<g id="ax-s1"><circle cx="2" cy="3" r="1"/></g>
<g id="ax-s2"><use href="#ax-s0"/><use href="#ax-s1"/></g>
<g id="ax-s3"><circle cx="12" cy="10" r="5"/></g>
<g id="ax-s4"><use href="#ax-s2"/><use href="#ax-s3"/></g>
</defs>
<g fill="currentColor" fill-rule="nonzero"><use href="#ax-s4"/></g>
</svg>
SVG
same root --project "$p" root.ax

# Invalid input must not leak a prefix even after the left operand
# already rendered successfully. Keep the source for every failure.
invalid() {
    local file="$p/reject$checks.ax"
    printf '%s\n' "$1" > "$file"
    reject "$file"
}
bad_shape() {
    invalid "Icon mark {
    shape = valid | bad
    Circle2 valid { radius = 2 }
    $1
}"
}
bad_icon() {
    invalid "Icon mark {
    shape = disc
    Circle2 disc { radius = 1 }
    $1
}"
}
invalid 'Circle2 dot { radius = 1 }'
invalid 'Icon mark {}'
invalid 'Icon mark { shape = missing }'
invalid 'Icon mark { shape = mark.shape }'
invalid 'Icon mark { shape = first, first = second, second = first }'
invalid 'Icon mark { shape = x + x, Circle2 x { radius = 1 } }'
invalid 'Icon mark { shape = 2 }'
invalid 'Icon mark { shape = dot, Circle2 dot { radius = 1 }, Circle2 dot { radius = 2 } }'
invalid 'Icon mark { shape = disc, Circle2 disc { radius = 3 }, shape = disc }'
invalid 'Circle2 { radius: Integer }
Icon mark { shape = disc, Circle2 disc { radius = 3 } }'
invalid '@draft
Icon mark { shape = disc, Circle2 disc { radius = 1 } }'

bad_icon 'fill = currentColor'
bad_icon 'fill = "#12"'
bad_icon 'fill = "#FF00FF88"'
bad_icon 'fill = "#GGG"'
bad_icon 'fill = "blue"'
bad_icon 'fill = "currentcolor"'
bad_icon 'fill = "#abc", fill = "#123"'
bad_icon 'width = 0'
bad_icon 'height = -1'
bad_icon 'width = 1000001'
bad_icon 'width = 12 + 12'
bad_shape 'Rect2 bad { width = 2 }'
bad_shape 'Rect2 bad { width = 1, height = 7, radius = 0.6 }'
bad_shape 'Rect2 bad { width = 7, height = 1, radius = 0.6 }'
bad_shape 'Rect2 bad { width = 2, height = 3, radius = -1 }'
bad_shape 'Circle2 bad { radius = 0 }'
bad_shape 'Circle2 bad { x = -1000001, radius = 1 }'
bad_shape 'Circle2 bad { radius = 1e999 }'
bad_shape 'Circle2 bad { radius = 1, radius = 2 }'
bad_shape 'Path2 bad { d = path }'

for path in '' 'L0 0' 'M0' 'M0 0 L1 Z' 'M0 0 C1 2 3 4 5' 'M0 0 Q0 1' \
            'M0 0z1' 'M0 0 A2 3 0 0 1 4 5' 'M0 0 <tag>' 'M,0 0' 'M0,,0' \
            'M0 0,' 'M0 0,Z' 'M0 0 H' 'M0 0 L1e 0' 'M0 0 H-1000001'; do
    bad_shape "Path2 bad { d = \"$path\" }"
done

# A cycle spanning two imported declarations must be rejected too.
cat > "$p/a.ax" <<'AX'
import { second } from "./b.ax"
first = second
Icon loop { shape = first }
AX
cat > "$p/b.ax" <<'AX'
import { first } from "./a.ax"
second = first
AX
reject --project "$p" a.ax

# A declaration at depth 24 is valid. The root shape and the final
# declaration account for two levels before counting parentheses.
parentheses() {
    local text=piece i
    for ((i=0; i<$1; i++)); do text="($text)"; done
    printf 'Icon mark {\n    shape = %s\n    Circle2 piece { radius = 2 }\n}\n' "$text"
}

# Repeating the same declaration still counts toward the expression
# token limit, but it should allocate just one shape.
tokens() {
    local text=piece i
    for ((i=1; i<$1; i++)); do text="$text | piece"; done
    printf 'Icon mark {\n    shape = %s\n    Circle2 piece { radius = 2 }\n}\n' "$text"
}

path_size() {
    printf 'Icon mark {\n    shape = p\n    Path2 p { d = "M0 0%*s" }\n}\n' "$(($1 - 4))" ''
}

# The 128 declarations and 127 internal unions are balanced. The final
# reuse adds just one operator, reaching the 256-node limit exactly.
nodes() {
    awk -v last="$1" 'BEGIN {
        for (i = 0; i < 128; i++) shape[i] = "s" i
        for (n = 128; n > 1; n /= 2) {
            for (i = 0; i < n; i += 2)
                shape[i/2] = "(" shape[i] " | " shape[i+1] ")"
        }
        print "Icon mark {"
        print "    shape = " shape[0] " | s0" last
        for (i = 0; i < 128; i++)
            print "    Circle2 s" i " { radius = " (i+1) " }"
        print "}"
    }'
}

# A flat chain is shallow for the parser but left-associative for SVG.
chain() {
    local text=a i
    for ((i=0; i<$1; i++)); do text="$text | b"; done
    printf 'Icon mark {\n    shape = %s\n    Circle2 a { radius = 2 }\n    Circle2 b { radius = 1 }\n}\n' "$text"
}

# One more difference doubles the expanded cost and adds one node.
# Cached declarations therefore still incur the rendering budget.
expansion() {
    local i
    printf 'Icon mark {\n    shape = s%d\n    Circle2 s0 { radius = 2 }\n' "$1"
    for ((i=1; i<=$1; i++)); do
        printf '    s%d = s%d \\ s%d\n' "$i" "$((i-1))" "$((i-1))"
    done
    echo '}'
}

parentheses 22 > "$p/nested.ax"
same dedup "$p/nested.ax"
parentheses 23 > "$p/deep.ax"
reject "$p/deep.ax"
tokens 384 > "$p/short.ax"
same dedup "$p/short.ax"
tokens 385 > "$p/long.ax"
reject "$p/long.ax"
path_size 8192 > "$p/path.ax"
same remove "$p/path.ax"
path_size 8193 > "$p/path-over.ax"
reject "$p/path-over.ax"

# Keep large references compact with the POSIX checksum and length of
# the complete original SVG. The next larger input must yield no image.
large() {
    local name=$1 sum=$2 bytes=$3
    cat > "$p/$name.ax"
    render "$p/$name.ax"
    local actual
    actual=$(cksum < "$dir/actual")
    if [[ $actual != "$sum $bytes" ]]; then
        echo "$name expected $sum $bytes, got $actual" >&2
        exit 1
    fi
}
large nodes 2589363969 14822 < <(nodes "")
nodes ' | s1' > "$p/nodes-over.ax"
reject "$p/nodes-over.ax"
large depth 2598896324 2206 < <(chain 32)
chain 33 > "$p/depth-over.ax"
reject "$p/depth-over.ax"
large budget 1411446486 2506 < <(expansion 10)
expansion 11 > "$p/budget-over.ax"
reject "$p/budget-over.ax"
# Folder settings can be indexed before the entry. Neither the implicit
# file nor the selector may change the origin of the icon path.
mkdir "$p/configured"
printf '%s\n' 'Axiom { stored = braces }' > "$p/configured/axiom.axiom"
cp "$p/default.ax" "$p/configured/entry.ax"
same default --project "$p/configured" entry.ax plain
same default --project "$p/configured" entry.ax
reject --project "$p/configured" entry.ax another

cat > "$p/multiline.ax" <<'AX'
now Icon
{
    shape = c
    Circle2 c { radius = 2 }
}
AX
same dedup "$p/multiline.ax"
cat > "$p/block.ax" <<'AX'
Icon silhouette {
    shape = p
    fill = """
        currentColor
    """
    Path2 p {
        d = """
          M0
          0
        """
    }
}
AX
same remove "$p/block.ax"
invalid 'Icon mark { shape = dot∪2, Circle2 dot { radius = 1 }, Circle2 "2" { radius = 2 } }'
invalid 'Dist coin { heads: Probability = 0.9 }
Icon mark { shape = dot, Circle2 dot { radius = 1 } }'
bad_shape 'Circle2 bad { radius = 1e-324 }'
bad_icon 'width = 1000000.00000000000001'
bad_icon 'height = 1.0000000000000000000000000000000000000000000000000000000000000001'
bad_shape 'Rect2 bad { width = 0.3, height = 4, radius = 0.15000000000000001 }'
echo "$checks SVG checks passed"
