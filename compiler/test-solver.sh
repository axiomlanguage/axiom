#!/usr/bin/env bash
# Exercise the complete heat solver and compare with the existing Rust generator.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-solver.XXXXXXXX")
export TMPDIR="$dir" LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
case "$target" in
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
"$compiler" check "$root/examples/numerics.axiom" > "$dir/library"
grep -Fxq 'Native library contracts and bodies checked.' "$dir/library"
cat "$root/examples/numerics.axiom" > "$dir/solver.ax"
cat >> "$dir/solver.ax" <<'AX'
main: Integer -> Integer ! {Terminal} = {
    n => {
        let s = settle(Plate {})
        decimal(s.sweeps)
        put(32)
        decimal(s.residual)
        put(32)
        decimal(s.heat[8, 8])
        put(32)
        decimal(s.heat[1, 16])
        put(32)
        decimal(peak(s.heat))
        put(32)
        decimal(lean(5))
        put(10)
        return 0
    }
}
AX
{ printf '%s' "$target"; cat "$dir/solver.ax"; } | "$compiler" > "$dir/solver.s" || {
    head -2 "$dir/solver.s" >&2
    exit 1
}
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/solver.s" -o "$dir/solver"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/solver" > "$dir/actual"
awk '
    function near(a,b) { return a-b < 1e-12 && b-a < 1e-12 }
    {
        for (i=1; i<=NF; i++)
            if ($i !~ /^[-+]?[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$/) exit 1
        if (NF != 6 || $1 != 38 || !near($2,8.134283650766994e-7) ||
            !near($3,0.22557621717810358) || !near($4,0.49619759585038364) ||
            !near($5,0.88098158443487806) || $6 != 1) exit 1
    }
    END { if (NR != 1) exit 1 }
' "$dir/actual" || { cat "$dir/actual" >&2; exit 1; }

reject() {
    local status=0
    printf 'main: Integer -> Integer ! {Terminal} = { x => { %s; return 0 } }\n' "$1" |
        "$compiler" check > "$dir/rejected" || status=$?
    [[ $status == 1 ]]
    grep -q '^axiomc [0-9]' "$dir/rejected"
}
reject 'var g = grid(2, 1, 1); each i in 0..1 { g[0, 0] = i }'
reject 'var total = 0; each i in 0..1 { total = total + i }'
reject 'var total = 0; each i in 0..1 { total = min(i, total) }'
reject 'each i in 0..1 { put(i) }'
reject 'each i in 0..1 { return i }'
reject 'var g = grid(2, 1, 1.0); g[1, 0] = true'
echo "Library, solver and six rejection checks passed for target $target"
