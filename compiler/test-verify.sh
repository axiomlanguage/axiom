#!/usr/bin/env bash
# Link a test entry point with the Axiom compiler's actual verifier.
# Feed it bad instruction streams that the front end must never produce.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler compiler.ax scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$3/axiom-verify.XXXXXXXX")
export TMPDIR="$dir"
sed 's/^main: /originalMain: /' "$2" > "$dir/fixture.ax"
cat >> "$dir/fixture.ax" <<'AX'
main: Integer -> Integer ! {Terminal, Storage, ExtendedStorage} = {
    unused in Integer => {
        // Use ordinary names and function metadata with a one-word argument.
        let fault = get(0)
        // Exercise actual partNode independently of the project index.
        // Sentinels in the output and packed input must both survive.
        if fault >= 102 and fault <= 104 {
            store(939999, 17)
            store(1552000, 23)
            store(77, 940000)
            if fault == 104 { store(77, 939999) }
            var i = 0
            var previous = 0
            while i < 122400 {
                let row = partNode(previous)
                if row != 940000 + i * 5 { return 3 }
                if previous != 0 and load(previous + 3) != row { return 4 }
                if load(row + 3) != 0 or load(row + 4) != 0 { return 5 }
                previous = row
                i = i + 1
            }
            if load(77) != 1552000 or load(939999) != 17 or load(1552000) != 23 { return 6 }
            if fault == 103 { return partNode(previous) }
            return 0
        }
        store(8, 400000)
        store(12, 302)
        store(signature(302), 1)
        store(signature(302) + 9, 1024)
        store(6, 1)
        if fault == 65 { return verifyCode(0) }
        instruction(11, 302, 1, 0)
        // A region has one entry by fallthrough and balanced exits.
        // Equal stack heights cannot make an edge across regions safe.
        if fault >= 105 and fault <= 115 {
            store(6, 200)
            if fault == 105 { instruction(4, 1, 1, 0) }
            if fault == 106 { instruction(4, 1, 35, 0) }
            if fault == 107 { instruction(4, 1, 3, 0) }
            if fault == 108 {
                instruction(4, 1, 3, 0)
                instruction(4, 3, 1, 0)
            }
            if fault == 109 {
                constantWord(1)
                instruction(4, 1, 3, 0)
                dropTop(0)
                instruction(4, 2, 1, 0)
            }
            if fault == 110 {
                instruction(4, 1, 3, 0)
                constantWord(1)
                instruction(4, 2, 1, 0)
                dropTop(0)
            }
            if fault == 111 {
                constantWord(1)
                branchFalse(1)
                instruction(4, 1, 3, 0)
                instruction(4, 2, 1, 0)
            }
            if fault == 112 {
                instruction(4, 1, 3, 0)
                constantWord(1)
                branchFalse(3)
                instruction(4, 2, 1, 0)
                labelHere(3)
            }
            if fault == 113 {
                instruction(4, 1, 3, 0)
                constantWord(1)
                setLocal(1)
                instruction(4, 2, 1, 0)
                fetchLocal(1)
                dropTop(0)
            }
            if fault == 114 {
                instruction(4, 1, 3, 0)
                constantWord(1)
                branchFalse(4)
                instruction(4, 2, 1, 0)
                instruction(4, 3, 3, 0)
                instruction(4, 4, 1, 0)
            }
            if fault == 115 {
                for i in 1..49 { instruction(4, i * 2, 3, 0) }
                for i in 1..49 { instruction(4, 101 - i * 2, 1, 0) }
            }
        }
        if fault == 66 { instruction(2, 43, 0, 0) }
        if fault == 67 { instruction(6, 32, 0, 0) }
        if fault == 68 { instruction(6, 1, 0, 0) }
        if fault == 69 { instruction(5, 1, 0, 0) }
        if fault == 70 {
            instruction(4, 1, 0, 0)
            instruction(4, 1, 0, 0)
        }
        if fault == 71 {
            instruction(1, 0, 0, 0)
            instruction(3, 1, 0, 0)
            instruction(1, 0, 0, 0)
            instruction(4, 1, 0, 0)
        }
        if fault == 72 {
            instruction(1, 0, 0, 0)
            instruction(3, 1, 0, 0)
            instruction(1, 0, 0, 0)
            instruction(7, 2, 0, 0)
            instruction(4, 1, 0, 0)
            instruction(6, 2, 0, 0)
            instruction(9, 0, 0, 0)
        }
        // A literal count without a corresponding table entry.
        if fault == 73 { store(26, 1) }
        // A private literal selects exactly one immutable class. Its
        // marker cannot authorize another class or a source position.
        if fault >= 116 and fault <= 119 {
            store(5, 406)
            if fault == 116 { linkText(signature(407), -1, 0) }
            if fault == 117 { linkText(signature(407), -1, 3) }
            if fault == 118 { linkText(signature(407), -2, 1) }
            if fault == 119 {
                if registerClass(1) != 0 or registerClass(2) != 1 { return 1 }
                if registerClass(1) != 0 or registerClass(2) != 1 or load(26) != 2 { return 2 }
            } else {
                store(5, 407)
            }
        }
        if fault == 74 { instruction(14, 302, 2, 0) }
        if fault == 75 {
            var n = 0
            while n < 65 {
                instruction(1, n, 0, 0)
                n = n + 1
            }
        }
        if fault == 76 { instruction(19, 0, 0, 0) }
        if fault == 77 { instruction(12, 0, 0, 0) }
        if fault >= 81 and fault <= 85 {
            instruction(1, 0, 0, 0)
            if fault < 84 { instruction(1, 0, 0, 0) }
            if fault == 81 { instruction(36, 1, 0, 0) }
            if fault == 82 { instruction(37, 43, 0, 0) }
            if fault == 83 { instruction(37, 256, 1, 0) }
            if fault == 84 { instruction(36, 0, 0, 0) }
            if fault == 85 { instruction(37, 257, 0, 0) }
            instruction(9, 0, 0, 0)
        }
        if fault >= 86 and fault <= 88 {
            if fault == 86 { instruction(38, 2, 0, 0) }
            if fault == 87 { instruction(38, 0, 0, 0) }
            if fault == 88 {
                store(signature(302) + 2, 15)
                instruction(38, 0, 0, 0)
            }
        }
        instruction(6, 0, 0, 0)
        if fault == 78 { instruction(15, 2, 0, 0) }
        if fault == 89 { store(signature(302) + 9, 0) }
        if fault == 97 or fault == 98 {
            store(signature(407), 1)
            if fault == 98 { store(signature(407) + 9, 1030) }
            instruction(14, 407, 1, 0)
        }
        if fault == 99 {
            store(signature(407), -15)
            store(signature(407) + 1, 301)
            instruction(9, 0, 0, 0)
            instruction(39, 407, 301, 0)
        }
        if fault == 100 { store(signature(302) + 10, 302) }
        instruction(13, 0, 0, 0)
        instruction(12, 0, 0, 0)
        if fault == 79 { store(8, load(8) + 1) }
        if fault == 80 { store(signature(302) + 10, 401) }
        if fault == 101 { store(8, 1552003) }
        return verifyCode(0)
    }
}
AX
"$compiler" compile < "$dir/fixture.ax" > "$dir/fixture.s" || {
    head -n 1 "$dir/fixture.s" >&2
    exit 1
}
"${CC:-cc}" "$dir/fixture.s" -o "$dir/fixture"
printf 'f' | "$dir/fixture"
for mode in g h; do
    code=0
    printf '%s' "$mode" | "$dir/fixture" > "$dir/message" || code=$?
    [[ $code == 1 ]]
    grep -q 'error 2$' "$dir/message"
done
echo "Render tree accepted 122400 rows and rejected both out-of-bounds cursors."
printf 'Z' | "$dir/fixture"
printf 'w' | "$dir/fixture"
for mode in A B C D E F G H I J K L M N O P Q R S T U V W X Y a b c d e i j k l m n o p q r s t u v; do
    code=0
    printf '%s' "$mode" | "$dir/fixture" > "$dir/message" || code=$?
    if [[ $mode == N || $mode == W ]]; then
        [[ $code == 1 ]] && grep -q 'error 7$' "$dir/message" || exit 1
    elif [[ $code != 70 ]] || ! grep -q '^Compiler rejected an unsafe instruction stream$' "$dir/message"; then
        echo "missed fault $mode, got status $code" >&2
        exit 1
    fi
done
echo "Verifier accepted two valid inputs and rejected all 44 faulty streams."
