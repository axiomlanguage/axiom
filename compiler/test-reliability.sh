#!/usr/bin/env bash
# Compile the real Axiom library as a separate project unit. The consumer
# below owns the fault injection and independently fixed encoding vectors.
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
    *) exit 2 ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d "$3/axiom-reliability.XXXXXXXX")
export TMPDIR="$dir"
echo "Reliability target $target, test files in $dir"
cp "$here/reliability.ax" "$dir/reliability.ax"
cat > "$dir/probe.ax" <<'AX'
import { Terminal } from "axiom:effects"
import { ProtectedWord, Integrity, clean, corrected, uncorrectable, rejected, Decoded, blockChecks, protect, decodeWord, validateWord, admitted, Ratio, chance, outcome } from "./reliability.ax"

// Bits 0 through 63 are the payload in little-endian order. Toggle the
// sign by crossing exactly half the word range, never by computing 2^63.
// For every other bit use the nonnegative low 63 bits to choose + or -.
flipData: (Integer, Integer) -> Integer ! {} = {
    (data, bit) => {
        if bit >= 64 { return data }
        let minimum = -9223372036854775808
        var low = data
        if data < 0 { low = data - minimum }
        if bit == 63 {
            if data < 0 { return low }
            return data + minimum
        }
        var mask = 1
        var i = 0
        while i < bit {
            mask = mask * 2
            i = i + 1
        }
        if quotient(low, mask) % 2 == 0 { return data + mask }
        return data - mask
    }
}

flipCheck: (Integer, Integer) -> Integer ! {} = {
    (check, bit) => {
        if bit < 64 { return check }
        return flipData(check, bit - 64)
    }
}

matrix: (Integer, Integer) -> Integer ! {Terminal} = {
    (data, check) => {
        let word: ProtectedWord = protect(data)
        if word.data != data or word.check != check { return 10 }
        let original: Decoded = decodeWord(data, check)
        if original.integrity != clean or original.data != data { return 11 }
        var singles = 0
        var doubles = 0
        var first = 0
        while first < 72 {
            let changed = flipData(data, first)
            let byte = flipCheck(check, first)
            let single = decodeWord(changed, byte)
            if single.integrity != corrected or single.data != data {
                decimal(first)
                return 12
            }
            singles = singles + 1
            var second = first + 1
            while second < 72 {
                let twice = decodeWord(flipData(changed, second), flipCheck(byte, second))
                if twice.integrity != uncorrectable or twice.data != 0 {
                    decimal(first)
                    put(32)
                    decimal(second)
                    return 13
                }
                doubles = doubles + 1
                second = second + 1
            }
            first = first + 1
        }
        decimal(data)
        put(32)
        decimal(singles)
        put(32)
        decimal(doubles)
        put(10)
        return 0
    }
}

// The only effect in this consumer comes after validation. The caller
// checks the exact bytes as well as the status returned on each path.
sendChecked: (Integer, Integer, Integer, Integer) -> Integer ! {Terminal} = {
    (data, check, low, high) => {
        let result = validateWord(data, check, low, high)
        if admitted(result) {
            if result.integrity != clean and result.integrity != corrected { return 92 }
            decimal(result.data)
            put(10)
            if result.integrity == corrected { return 1 }
            return 0
        }
        if result.data != 0 { return 90 }
        if result.integrity == rejected { return 2 }
        if result.integrity == uncorrectable { return 3 }
        return 91
    }
}

invalidByte: Integer -> Bool ! {} = {
    byte => {
        let bad = decodeWord(17, byte)
        return bad.integrity == uncorrectable and bad.data == 0
    }
}

ratioIs: (List(Integer), Integer, Integer, Integer) -> Bool ! {} = {
    (weights, index, numerator, denominator) => {
        let answer: Ratio = chance(weights, index)
        return answer.numerator == numerator and answer.denominator == denominator
    }
}

invalidTable: List(Integer) -> Bool ! {} = {
    weights => ratioIs(weights, 0, 0, 0) and outcome(weights, 0) == -1
}

tickets: Integer -> Integer ! {} = {
    unused => {
        let weights: List(Integer) = [2, 0, 4]
        if not ratioIs(weights, 0, 1, 3) { return 20 }
        if not ratioIs(weights, 1, 0, 1) { return 21 }
        if not ratioIs(weights, 2, 2, 3) { return 22 }
        if not ratioIs(weights, -1, 0, 0) or not ratioIs(weights, 3, 0, 0) { return 23 }
        var ticket = 0
        while ticket < 6 {
            var wanted = 2
            if ticket < 2 { wanted = 0 }
            if outcome(weights, ticket) != wanted { return 24 }
            ticket = ticket + 1
        }
        if outcome(weights, -1) != -1 or outcome(weights, 6) != -1 { return 25 }
        if not invalidTable([]) or not invalidTable([0, 0]) { return 26 }
        if not invalidTable([3, -1]) or not invalidTable([-9223372036854775808]) { return 27 }
        if not invalidTable([9223372036854775807, 1]) { return 28 }
        let edge: List(Integer) = [0, 9223372036854775807, 0]
        if not ratioIs(edge, 1, 1, 1) or not ratioIs(edge, 0, 0, 1) { return 29 }
        if outcome(edge, 0) != 1 or outcome(edge, 9223372036854775806) != 1 { return 30 }
        if outcome(edge, 9223372036854775807) != -1 { return 31 }
        let large: List(Integer) = [4611686018427387903, 4611686018427387904]
        if not ratioIs(large, 0, 4611686018427387903, 9223372036854775807) { return 32 }
        if outcome(large, 4611686018427387902) != 0 or outcome(large, 4611686018427387903) != 1 { return 33 }
        return 0
    }
}

// Each group carries eight physical Hamming positions. Count
// contributions from the definition, independent of the packed formula.
checkOctets: Integer -> Integer ! {} = {
    unused => {
        if blockChecks(-1, 0) != -1 or blockChecks(256, 0) != -1 { return 42 }
        if blockChecks(1, -1) != -1 or blockChecks(1, 9) != -1 { return 43 }
        for group in 0..8 {
            for byte in 0..255 {
                var packed = blockChecks(byte, group)
                var mask = 1
                for lane in 0..7 {
                    var bits = byte
                    var expected = 0
                    for i in 0..7 {
                        let position = 128 + 8 * group + i
                        if bits % 2 == 1 { expected = expected + quotient(position, mask) % 2 }
                        bits = quotient(bits, 2)
                    }
                    if lane >= 3 { expected = expected % 2 }
                    if packed % 64 != expected { return 44 }
                    packed = quotient(packed, 64)
                    mask = mask * 2
                }
                if packed != 0 { return 45 }
            }
        }
        return 0
    }
}

main: Integer -> Integer ! {Terminal} = {
    unused => {
        let mode = get(0)
        // Rust data patterns 0, 1, all ones, top bit only, 0123456789abcdef.
        // Seven parity columns cover positions 1..71, followed by total parity.
        if mode == 48 { return matrix(0, 0) }
        if mode == 49 { return matrix(1, 131) }
        if mode == 50 { return matrix(-1, 255) }
        if mode == 51 { return matrix(-9223372036854775808, 199) }
        if mode == 52 { return matrix(81985529216486895, 156) }
        // For 17 the check byte is 10. Change payload bits, check bits or both.
        if mode == 65 { return sendChecked(17, 10, 17, 17) }
        if mode == 66 { return sendChecked(-9223372036854775791, 10, 0, 19) }
        if mode == 67 { return sendChecked(-9223372036854775791, 2, 0, 19) }
        if mode == 68 { return sendChecked(17, 10, 0, 16) }
        if mode == 69 { return sendChecked(16, 10, 0, 16) }
        if mode == 70 { return sendChecked(17, 138, 0, 17) }
        if mode == 71 { return sendChecked(-1, 255, -1, 0) }
        if mode == 72 { return sendChecked(17, 266, 0, 19) }
        if mode == 73 { return sendChecked(17, -1, 0, 19) }
        if mode == 74 { return sendChecked(17, 10, 19, 18) }
        if mode == 75 {
            if not invalidByte(-1) or not invalidByte(256) or not invalidByte(266) { return 40 }
            // Syndrome 74 with odd parity is outside the 71 protected positions.
            if not invalidByte(64) { return 41 }
            return 0
        }
        if mode == 76 { return tickets(0) }
        if mode == 77 { return checkOctets(0) }
        return 99
    }
}
AX

"$compiler" check --project "$dir" probe.ax > "$dir/check" || {
    head -3 "$dir/check" >&2
    exit 1
}
printf 'Native contracts and bodies checked.\n' | cmp - "$dir/check"
"$compiler" compile --target "$platform" --project "$dir" probe.ax > "$dir/test.s" || {
    head -3 "$dir/test.s" >&2
    exit 1
}
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/test.s" -o "$dir/test"
run_case() {
    local selector=$1 expected=$2 code=0
    printf '%s' "$selector" > "$dir/input"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/test" < "$dir/input" > "$dir/$selector.out" || code=$?
    if [[ $code != "$expected" ]] || ! printf '%b' "$3" | cmp - "$dir/$selector.out"; then
        echo "Case $selector expected exit $expected, got $code with output" >&2
        head -c 120 "$dir/$selector.out" >&2
        exit 1
    fi
}

# Keep the immutable arena local to one word and all its mutations.
run_case 0 0 '0 72 2556\n'
run_case 1 0 '1 72 2556\n'
run_case 2 0 '-1 72 2556\n'
run_case 3 0 '-9223372036854775808 72 2556\n'
run_case 4 0 '81985529216486895 72 2556\n'
run_case A 0 '17\n'
run_case B 1 '17\n'
run_case C 3 ''
run_case D 2 ''
run_case E 2 ''
run_case F 1 '17\n'
run_case G 0 '-1\n'
run_case H 3 ''
run_case I 3 ''
run_case J 2 ''
run_case K 0 ''
run_case L 0 ''
run_case M 0 ''
echo "All 18432 octet digits matched for target $target"
echo "5 clean words, 360 single flips, 12780 double flips, command and distribution checks passed for target $target"
# Run the actual binary reader on coherent nine-byte inputs. Read
# exactly one frame and check both status and bytes written.
cp "$here/checked-reading.ax" "$dir/"
"$compiler" compile --target "$platform" --project "$dir" checked-reading.ax > "$dir/reading.s" || {
    head -3 "$dir/reading.s" >&2
    exit 1
}
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/reading.s" -o "$dir/reading"
reading() {
    local input=$1 expected=$2 output=$3 code=0
    printf '%b' "$input" > "$dir/reading.input"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/reading" < "$dir/reading.input" > "$dir/reading.out" || code=$?
    if [[ $code != "$expected" ]] || ! printf '%b' "$output" | cmp - "$dir/reading.out"; then
        echo "Unexpected reading for $input. Expected exit $expected, received $code" >&2
        exit 1
    fi
}
zeros='\000\000\000\000\000\000\000'
reading "\0021$zeros\0012" 0 '17\n'
reading "\0020$zeros\0012" 0 '17\n'
reading "\0021$zeros\0212" 0 '17\n'
reading "\0021\000\000\000\000\000\000\0200\0012" 0 '17\n'
reading "\0022$zeros\0012" 1 ''
reading "\0020$zeros\0013" 1 ''
reading "\0100$zeros\0013" 1 ''
reading '\0377\0377\0377\0377\0377\0377\0377\0377\0377' 1 ''
reading "\0021$zeros" 1 ''
reading "\0021$zeros\0012\000" 1 ''
echo "10 binary reading checks passed for target $target"
# One reference and three possible flip boundaries per bit and sample.
"$compiler" compile --target "$platform" --project "$here" bit-impact.ax > "$dir/impact.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/impact.s" -o "$dir/impact"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/impact" > "$dir/observed"
diff -u - "$dir/observed" <<'TABLE'
0 0 0 1
1 0 0 2
2 8 8 4
3 8 8 8
4 16 16 16
5 32 32 32
6 48 64 64
7 48 128 128
TABLE
echo "All eight impact rows matched for target $target"
