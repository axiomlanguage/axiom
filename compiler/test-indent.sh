#!/usr/bin/env bash
# Run the native view command on a task-owned disk directory.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-indent.XXXXXXXX")
export TMPDIR="$dir"
checks=0

convert() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" view - --from "$1" --as "$2"
}

same() {
    convert "$1" "$2" < "$dir/$3" > "$dir/output"
    cmp "$dir/$4" "$dir/output"
    checks=$((checks + 1))
}

reject() {
    local result=0
    printf '%b' "$1" > "$dir/invalid"
    convert indent braces < "$dir/invalid" > "$dir/rejected" 2> "$dir/diagnostic" || result=$?
    if [[ $result != 1 ]]; then
        echo "Expected invalid indentation, got status $result in $dir/invalid" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

cat > "$dir/shop.braces" <<'AX'
module Shop {
    Order {
        total: Natural
    }
    save: Order -> Result = {
        Order => saved
    }
    Empty {
    }
}
AX
cat > "$dir/shop.indent" <<'AX'
module Shop:
    Order:
        total: Natural
    save: Order -> Result =
        Order => saved
    Empty {
    }
AX
same braces indent shop.braces shop.indent
same indent braces shop.indent shop.braces
same indent indent shop.indent shop.indent
# Opening a body permits any strictly deeper width. Only earlier widths
# are allowed on dedent. The normalized form always uses four spaces.
printf 'module Shop:\n  Order:\n     total: Natural\n  save: Order -> Result =\n   Order => saved\n  Empty {\n  }' > "$dir/widths"
same indent braces widths shop.braces

cat > "$dir/mixed.braces" <<'AX'
// header

project "Küche" {

    doc """
  keep : =
{ // not a comment
    }
"""
    /* a
  [wrong) indentation
    */
    text: Text = "title:"
    ends:
    standalone =
    \literal
    test ==
    // colon:
    items = [
        "a", "b"
    ]
    if ok {
        inner {
            pass
        }
    } else {
        pass
    }
    other { // comment on a head
        leave
    }
    X {}
}
AX
cat > "$dir/mixed.indent" <<'AX'
// header

project "Küche":

    doc """
  keep : =
{ // not a comment
    }
"""
    /* a
  [wrong) indentation
    */
    text: Text = "title:"
    \ends:
    \standalone =
    \\literal
    test ==
    // colon:
    items = [
        "a", "b"
    ]
    if ok {
        inner {
            pass
        }
    } else {
        pass
    }
    other { // comment on a head
        leave
    }
    X {}
AX
same braces indent mixed.braces mixed.indent
same indent braces mixed.indent mixed.braces

# Retain every interior byte, including tabs, trailing spaces and blank
# runs inside a text or comment. Blank lines outside them follow fmt.
printf 'A:\n  doc """x  \n\t  y   \n\n\n  z"""\n\n\n  /* x  \n \t } */\n\nend\n' > "$dir/verbatim.indent"
printf 'A {\n    doc """x  \n\t  y   \n\n\n  z"""\n\n    /* x  \n \t } */\n}\n\nend\n' > "$dir/verbatim.braces"
same indent braces verbatim.indent verbatim.braces

reject 'Shop:\nnext = 1\n'
reject 'Shop:\n\n  \n'
reject 'Shop:\n\titem\n'
reject 'Shop:\n    item\n  other\n'
reject 'Shop:\n   item\n    deeper\n'
reject '  item\n'
reject 'Shop: // no body opener\n  item\n'
reject 'Shop:\n  body =\n'
reject 'Shop:\n  x = [1, 2)\n'
reject 'Shop:\n  item }\n'
reject 'Shop:\n  doc """open\n'
reject 'Shop:\n  /* open\n'
reject 'Shop:\r\n  body\r\n'
reject '@draft\nShop:\n  body\n'
echo "$checks indentation checks passed"
