#!/usr/bin/env bash
# Same arguments, CC and AXIOM_RUNNER as test-grid.sh.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
target=$2
case "$target" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) echo "Expected 1, 2, 3 or 4" >&2; exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-workspace-io.XXXXXXXX")
dir=$(cd "$dir" && pwd)
export TMPDIR="$dir"
echo "Axiom workspace IO $platform, test files in $dir"
checks=0
timer=()
if command -v timeout >/dev/null; then
    timer=(timeout 15)
elif command -v gtimeout >/dev/null; then
    timer=(gtimeout 15)
fi

build_workspace() {
    cat > "$dir/$1.ax"
    "$compiler" compile --target "$platform" "$dir/$1.ax" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_workspace() {
    local name=$1 expected=$2 actual=0
    shift 2
    printf 'PQR' > "$dir/$name.in"
    printf '%s' "$expected" > "$dir/$name.expected"
    # A leak of even one descriptor per iteration must be observable.
    (ulimit -S -n 64
     ${timer[@]+"${timer[@]}"} ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name" "$@") \
        < "$dir/$name.in" > "$dir/$name.out" || actual=$?
    if [[ $actual != 0 ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name expected '$expected' and success for '$*', got exit $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_workspace() {
    local actual=0
    printf '%smain: Integer -> Integer ! {%s} = { x => %s }\n' "$target" "$2" "$3" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || actual=$?
    if [[ $actual != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 expected one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

root="$dir/read only"
mkdir -p "$root/nested/sub" "$dir/outside" "$root/d" "$root/ü あ dir"
printf ABC > "$root/a"
printf D > "$root/nested/sub/b"
printf E > "$root/..ok"
printf F > "$root/a\\b"
printf G > "$root/ü あ"
printf Z > "$dir/outside/private"
: > "$root/empty"
mkfifo "$root/pipe"
ln -s a "$root/inside-link"
ln -s ../outside/private "$root/outside-link"
ln -s ../outside "$root/directory-link"
ln -s nested "$root/parent-link"
ln -s sub "$root/nested/sub-link"
ln -s missing "$root/broken-link"
ln -s "$root" "$dir/linked-root"

# A miss must leave the buffered Q in stdin. A successful open must
# instead start at the selected file and stay at EOF after its last byte.
build_workspace probe <<'AX'
main: Integer -> Integer ! {Terminal, Process, Files, Storage} = {
    x => {
        var n = 0
        while argumentByte(2, n) >= 0 {
            store(5 + n, argumentByte(2, n))
            n = n + 1
        }
        if get(0) != 80 { return 1 }
        if workspaceInput(1, 5, n) == 0 { return put(get(0)) }
        put(43)
        var c = get(0)
        while c >= 0 { put(c); c = get(0) }
        if get(0) != -1 { return 2 }
        return 0
    }
}
AX
expect_workspace probe +ABC "$root" a
expect_workspace probe +D "$root" nested/sub/b
expect_workspace probe +E "$root" ..ok
expect_workspace probe +G "$root" "ü あ"
expect_workspace probe + "$root" empty
for path in '' / "$root/a" '.' '..' './a' '../outside/private' 'nested/../a' \
            'nested/./sub/b' 'nested//sub/b' 'nested/' 'a/' 'a\b' 'a/b' nested \
            missing inside-link outside-link directory-link/private broken-link pipe; do
    expect_workspace probe Q "$root" "$path"
done
expect_workspace probe Q "$dir/linked-root" a
expect_workspace probe Q "$dir/absent" a
expect_workspace probe Q "$root/a" a
expect_workspace probe Q

# Directory mode alone must select the guarded helper. Reading from
# stdin resumes at Q on both success and failure.
build_workspace directory <<'AX'
main: Integer -> Integer ! {Terminal, Process, Files, Storage} = {
    x => {
        var n = 0
        while argumentByte(2, n) >= 0 {
            store(5 + n, argumentByte(2, n))
            n = n + 1
        }
        if get(0) != 80 { return 1 }
        decimal(workspaceDirectory(1, 5, n))
        return put(get(0))
    }
}
AX
for path in nested nested/sub d 'ü あ dir'; do
    expect_workspace directory 1Q "$root" "$path"
done
for path in '' . .. ./nested nested/. nested/.. /nested nested/ 'nested//sub' \
            'nested\sub' a nested/sub/b a/child missing pipe directory-link \
            parent-link parent-link/sub nested/sub-link broken-link; do
    expect_workspace directory 0Q "$root" "$path"
done
expect_workspace directory 0Q "$dir/linked-root" nested
expect_workspace directory 0Q "$root/a" nested

# A missing file after a successful read preserves the previous stream.
# Replacing a stream discards unread bytes and does not leak descriptors.
build_workspace switch <<'AX'
main: Integer -> Integer ! {Terminal, Process, Files, Storage} = {
    x => {
        store(1048575, 97)
        let path = "nested/sub/b"
        for i in 0..count(path) - 1 { store(i, byteAt(path, i)) }
        for i in 1..256 {
            if workspaceInput(1, 1048575, 1) != 1 or get(0) != 65 { return 1 }
            if workspaceDirectory(1, 0, count(path) - 2) != 1 { return 7 }
            if workspaceDirectory(1, 0, count(path)) != 0 { return 8 }
            if workspaceInput(1, 0, count(path) - 1) != 0 or get(0) != 66 { return 2 }
            if workspaceInput(1, 0, count(path)) != 1 or get(0) != 68 { return 3 }
            if workspaceInput(1, 0, 6) != 0 or get(0) != -1 { return 4 }
            if workspaceInput(1, 1048575, 1) != 1 or get(0) != 65 { return 5 }
            fileInput(2)
            if workspaceDirectory(1, 0, 6) != 1 { return 9 }
            if get(0) != 90 or get(0) != -1 { return 6 }
        }
        return 0
    }
}
AX
expect_workspace switch '' "$root" "$dir/outside/private"

# Check full-width cells, argument bounds, end-of-store arithmetic,
# and the last available byte in the 4096-byte path buffer.
build_workspace bounds <<'AX'
main: Integer -> Integer ! {Terminal, Process, Files, Storage} = {
    x => {
        let high = 9223372036854775807
        store(0, 97)
        store(1048575, 97)
        if workspaceInput(0, 0, 1) != 0 or workspaceInput(-1, 0, 1) != 0 { return 1 }
        if workspaceInput(2, 0, 1) != 0 or workspaceInput(high, 0, 1) != 0 { return 2 }
        if workspaceInput(1, -1, 1) != 0 or workspaceInput(1, high, 1) != 0 { return 3 }
        if workspaceInput(1, 1048576, 1) != 0 or workspaceInput(1, 1048575, 2) != 0 { return 4 }
        if workspaceInput(1, 0, 0) != 0 or workspaceInput(1, 0, -1) != 0 { return 5 }
        if workspaceInput(1, 0, high) != 0 or workspaceInput(1, 0, 4096) != 0 { return 6 }
        if workspaceInput(1, 0, 2) != 0 { return 7 }
        store(0, 353)
        if workspaceInput(1, 0, 1) != 0 { return 8 }
        store(0, -159)
        if workspaceInput(1, 0, 1) != 0 { return 9 }
        for i in 0..4094 { store(i, 97) }
        if workspaceInput(1, 0, 4095) != 0 { return 10 }
        if workspaceInput(1, 0, 1) != 1 or get(0) != 65 { return 11 }
        store(1048575, 100)
        if workspaceDirectory(1, 1048575, 1) != 1 { return 12 }
        if workspaceDirectory(1, 1048575, 2) != 0 { return 13 }
        if workspaceDirectory(0, 1048575, 1) != 0 or workspaceDirectory(2, 1048575, 1) != 0 { return 14 }
        if workspaceDirectory(1, high, 1) != 0 or workspaceDirectory(1, 0, high) != 0 { return 15 }
        store(1048575, 356)
        if workspaceDirectory(1, 1048575, 1) != 0 or get(0) != 66 { return 16 }
        return 0
    }
}
AX
expect_workspace bounds '' "$root"

all='Terminal, Storage, Process, Files'
for op in workspaceInput workspaceDirectory; do
    call="$op(1, 0, 1)"
    reject_workspace "$op-noTerminal" 'Storage, Process, Files' "$call"
    reject_workspace "$op-noStorage" 'Terminal, Process, Files' "$call"
    reject_workspace "$op-noProcess" 'Terminal, Storage, Files' "$call"
    reject_workspace "$op-noFiles" 'Terminal, Storage, Process' "$call"
    reject_workspace "$op-tooFew" "$all" "$op(1, 1)"
    reject_workspace "$op-tooMany" "$all" "$op(1, 0, 1, 2)"
    reject_workspace "$op-textRoot" "$all" "$op(\"root\", 0, 1)"
    reject_workspace "$op-badOffset" "$all" "$op(1, true, 1)"
    reject_workspace "$op-badLength" "$all" "$op(1, 0, 1.0)"
    reject_workspace "$op-reserved" "$all" "{ let $op = 3; return $op }"
done
printf '%s workspace input and directory checks passed for %s\n' "$checks" "$platform"
