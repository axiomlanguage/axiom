#!/usr/bin/env bash
# Usage: compiler/test.sh path/to/axiomc target-digit existing-scratch-directory
# CC and AXIOM_RUNNER may each name a single executable, e.g. a cross linker
# driver and a wrapper for running the resulting Linux programs.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
target=$2
case "$target" in
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) echo "Expected 1, 2, 3 or 4" >&2; exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-test.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom target $target, test files in $dir"
checks=0

# Keep the prefixed input, all output and the executable to reproduce a failure.
build_sample() {
    local name=$1
    { printf '%s' "$target"; cat; } > "$dir/$name.input"
    if ! "$compiler" < "$dir/$name.input" > "$dir/$name.s"; then
        echo "Compilation failed for $name" >&2
        head -n 2 "$dir/$name.s" >&2
        exit 1
    fi
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name"
}

run_sample() {
    local name=$1 sample=$2 code=$3 input=$4 expected=$5 actual=0
    printf '%b' "$input" > "$dir/$name.in"
    printf '%b' "$expected" > "$dir/$name.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$sample" < "$dir/$name.in" > "$dir/$name.out" || actual=$?
    if [[ $actual != "$code" ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name failed. Expected status $code, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Rejecting a file must never emit even a partial assembly preamble.
reject() {
    local name=$1 actual=0
    "$compiler" < "$dir/$name.input" > "$dir/$name.out" || actual=$?
    if [[ $actual != 1 || $(wc -l < "$dir/$name.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$name.out"; then
        echo "Expected a single diagnostic for $name, received status $actual" >&2
        head -n 2 "$dir/$name.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Run the same Axiom command policy as the WebAssembly suite, without a Rust host.
platforms=(unused x86_64-linux aarch64-linux x86_64-macos arm64-macos)
cli=$(cd "$(dirname "$0")/../crates/axiom-cli" && pwd)
"$compiler" compile --target "${platforms[$target]}" --project "$cli" tests/commands.ax > "$dir/commands.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/commands.s" -o "$dir/commands"
run_sample commands commands 0 '' ''

# Resolve calls in both directions, keep arguments left to right, and exercise
# pure recursion, two distinct names with the same hash, and nested scopes.
build_sample program <<'AX'
gcd: (Integer, Integer) -> Integer ! {} = {
    (a, b) in (Integer, Integer) => {
        if b == 0 {
            return a
        }
        return gcd(b, a % b)
    }
}
main: Integer -> Integer ! {Terminal, Storage} = {
    x in Integer => {
        decimal(gcd(1071, 462))
        put(32)
        decimal(fib(10))
        put(32)
        decimal(pack(get(0), get(0), get(0), get(0), get(0), get(0)))
        put(32)
        decimal(get(0))
        put(10)
        // p160 and p206 both hash to 6421.
        let p160 = 100
        let p206 = 7
        var i = 0
        while i < 4 {
            let square = i * i
            store(i, square)
            i = i + 1
        }
        store(1048575, 9223372036854775807)
        if isMax(load(1048575)) {
            decimal(load(0) + load(1) + load(2) + load(3))
        } else {
            return 1
        }
        put(32)
        decimal(load(4))
        put(32)
        decimal(p160 - p206 * 3)
        put(10)
        return x
    }
}
pack: (Integer, Integer, Integer, Integer, Integer, Integer) -> Integer ! {} = {
    (a, b, c, d, e, f) => {
        return a + b * 10 + c * 100 + d * 1000 + e * 10000 + f * 100000
    }
}
fib: Natural -> Natural ! {} = {
    n in Natural => {
        if n < 2 {
            return n
        }
        return fib(n - 1) + fib(n - 2)
    }
}
isMax: Integer -> Bool ! {} = {
    n in Integer => {
        return n == 9223372036854775807
    }
}
AX
run_sample functions program 0 '\001\002\003\004\005\006' '21 55 654321 -1\n14 0 79\n'

# Confirm sign handling, precedence, the upper halves of 64-bit words and
# the distinction between truncating division and a Euclidean remainder.
build_sample arithmetic <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x in Integer => {
        let min = x - 9223372036854775807 - 1
        decimal(min)
        put(32)
        decimal(quotient(x - 13, 4))
        put(32)
        decimal(quotient(13, x - 4))
        put(32)
        decimal((x - 13) % 4)
        put(32)
        decimal((x - 13) % (x - 4))
        put(32)
        decimal((x - 1) % min)
        put(32)
        decimal(2147483648 * 2147483648)
        put(10)
        if min >= x {
            return 1
        }
        if min > x {
            return 2
        }
        if x <= min {
            return 3
        }
        if x != 0 {
            return 4
        }
        return 0
    }
}
AX
run_sample signed arithmetic 0 '' '-9223372036854775808 -3 -3 3 3 9223372036854775807 4611686018427387904\n'

# Range endpoints are inclusive. An empty range and an unreachable operand
# must both leave the invalid input untouched.
build_sample range <<'AX'
main: Integer -> Integer ! {} = {
    x in Integer => {
        var count: Natural = 0
        for i in 9223372036854775805..9223372036854775807 {
            count = count + 1
        }
        for j in 4..3 {
            count = quotient(1, x)
        }
        if count == 3 or 1 / x == 1 {
            if not false and (false and 1 / x == 0) {
                return 1
            }
            return 42
        }
        return 2
    }
}
AX
run_sample inclusive range 42 '' ''
build_sample frozen <<AX
$(cat "$(dirname "$0")/order-sample.ax")
main: Integer -> Integer ! {} = { n => frozen(5) }
AX
run_sample snapshot frozen 9 '' ''

# Bytes that resemble assembly, printf formats or directives are just data.
build_sample text <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x in Integer => {
        out("")
        out("%s%n")
        line("\n.globl main\n\"quoted\"\\")
        put(byteAt("AB\t", 2))
        put(byteAt("AB\t", 0))
        put(0)
        put(255)
        stop(23)
        return 0
    }
}
AX
run_sample literal text 23 '' '%s%n\n.globl main\n"quoted"\\\n\tA\000\0377'

# Pick each fault at run time. None may reach the output after the branch,
# corrupt another cell, or escape as a hardware fault or signal.
build_sample guards <<'AX'
positive: Natural -> Natural ! {} = {
    n in Natural => {
        return n
    }
}
below: Integer -> Natural ! {} = {
    n in Integer => {
        return n - 1
    }
}
recurse: Integer -> Integer ! {} = {
    n in Integer => {
        return recurse(n + 1)
    }
}
main: Integer -> Integer ! {Terminal, Storage} = {
    x in Integer => {
        let mode = get(0)
        let max = 9223372036854775807
        let min = x - max - 1
        if mode == 65 { decimal(load(1048576)) }
        if mode == 66 { store(x - 1, 1) }
        if mode == 67 { store(1048576, 1) }
        if mode == 68 { decimal(load(min)) }
        if mode == 69 { put(256) }
        if mode == 70 { put(x - 1) }
        if mode == 71 { decimal(max + 1) }
        if mode == 72 { decimal(min - 1) }
        if mode == 73 { decimal(max * 2) }
        if mode == 74 { decimal(1 / x) }
        if mode == 75 { decimal(quotient(min, x - 1)) }
        if mode == 76 { decimal(min % (x - 1)) }
        if mode == 77 { decimal(1 % x) }
        if mode == 78 { decimal(byteAt("AB", 2)) }
        if mode == 79 { decimal(byteAt("AB", x - 1)) }
        if mode == 80 { decimal(byteAt("", 0)) }
        if mode == 81 { decimal(positive(x - 1)) }
        if mode == 82 { decimal(below(x)) }
        if mode == 83 { decimal(recurse(x)) }
        line("ok")
        return 0
    }
}
AX
run_sample control guards 0 T 'ok\n'
for fault in A B C D E F G H I J K L M N O P Q R S; do
    run_sample "guard-$fault" guards 70 "$fault" ''
done

bad_body() {
    printf '%smain: Integer -> Integer ! %s = { x in Integer => { %s } }\n' "$target" "$2" "$3" > "$dir/$1.input"
    reject "$1"
}
bad_body unbound '{}' 'return y'
bad_body duplicate '{}' 'let a = 1
let a = 2
return a'
bad_body uninitialized '{}' 'let a = a
return a'
bad_body immutable '{}' 'let y = 0
y = 2
return y'
bad_body scope '{}' 'if x == 0 { let inside = 7 }
return inside'
bad_body incomplete '{}' 'if x == 0 { return 1 }'
bad_body unknown '{}' 'return noSuchFunction(0)'
bad_body argument '{}' 'return main(x, x)'
bad_body wrongType '{}' 'return true'
bad_body underflow '{}' 'return 1 +'
bad_body large '{}' 'return 9223372036854775808'
bad_body effect '{}' 'return load(0)'
bad_body output '{Storage}' 'return put(65)'
bad_body storage '{Terminal}' 'return store(0, 1)'
bad_body badEffect '{Terminal, Terminal}' 'return x'
bad_body badEscape '{Terminal}' 'return line("x\q")'
bad_body badString '{Terminal}' 'return line("unterminated)'
bad_body openComment '{}' 'return x /*'
bad_body unsupported '{}' 'return [1, 2, 3]'
bad_body badArity '{Storage}' 'return store(x)'
printf '%smain: Integer -> Integer ! {} = { x => { return f(x) } }
f: Integer -> Integer ! {Terminal} = { x => { return put(x) } }\n' "$target" > "$dir/indirectEffect.input"
reject indirectEffect
printf '%smain: Integer -> Integer ! {} = { x => { return 0 } }\000' "$target" > "$dir/nul.input"
reject nul
printf '%s' "$target" > "$dir/empty.input"
reject empty
printf '9' > "$dir/target.input"
reject target
printf '%s checks passed for target %s\n' "$checks" "$target"
