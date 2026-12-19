# Probabilities and checked effects

Probability measures how often an outcome is selected in a model. An effect
changes or observes something outside the computation. They are separate: a
pure operation can describe uncertain outcomes, and writing a fixed value can
be deterministic and still be an effect.

## Describe a probability in Axiom

The scalar checker can already express the interval for a number:

```axiom
Probability = Number & 0..1
chance: Probability = 0.25
```

A finite distribution lists its outcome probabilities explicitly:

```axiom
Probability = Number & 0..1

Dist dieRoll {
    Outcomes = {hit, miss}
    hit: Probability = 0.25
    miss: Probability = 0.75
}
```

The checker verifies an exact total of one and rejects duplicates and probabilities
outside the interval. The optional Outcomes set demands exact coverage. Entries
use plain decimal literals with up to 18 fractional digits after removing trailing
zeros; the checker does not execute a draw.

The Rust host API's
`Distribution::new(&[1, 3])` models two outcomes with exact probabilities
`1/4` and `3/4`. A uniformly chosen ticket in `0..total_weight()` (exclusive
upper bound) selects an outcome. The caller supplies the ticket; the model
does not read a random source. Empty and zero-total distributions and sums
that overflow a 64-bit unsigned integer are rejected.

## Native Axiom examples

With a built `axiomc` on the command path, run these commands at the
repository root. The [library](../compiler/reliability.ax) is pure Axiom.
The [reader](../compiler/checked-reading.ax) consumes one complete frame
from standard input and accepts readings from 0 to 63.

```sh
axiomc values compiler/probability.axiom
axiomc compile --project . compiler/checked-reading.ax > reading.s
cc reading.s -o reading
printf '\021\000\000\000\000\000\000\000\012' | ./reading
printf '\020\000\000\000\000\000\000\000\012' | ./reading
```

Both frames print 17. The second has one changed payload bit.
Replacing the first byte with octal 022 changes two bits and the
reader exits with status 1 without printing a reading. A short or
extra-long frame, or a value outside the permitted range, also fails.
The first eight bytes carry a signed two's-complement word in
little-endian order. The last byte carries seven Hamming checks and
overall parity. The representation covers every 64-bit pattern.

The encoder groups the 72 positions into nine octets. Each contributes
eight counts, one per check or parity bit. Each count uses six bits.
At most four contributions per octet reach any count, so the sum of
nine octets stays below 64 in each position. The low bit of each count
gives its parity. This packed sum fits in 48 bits.

`protect` encodes a trusted value. `decodeWord` and `validateWord`
return the payload and an integrity status. The latter applies an
inclusive range after correction. Rejection clears the payload. A caller
must check the status even when zero is a valid reading. The sample
calls its output function only when `admitted` succeeds. This does not
make arbitrary I/O fault tolerant. Three or more flips can go unnoticed
or be miscorrected. The decoder and the original computation must work.

`chance` reduces the weight at a zero-based index to a fraction.
`outcome` chooses the index for a supplied ticket in the half-open range
from zero to the total. A zero weight receives no tickets. The native
list is limited to 31 entries and the sum must fit a positive signed
64-bit integer. An invalid request gives the pair `0/0` or index −1.
The separate structural `Dist` check uses units of one quintillionth
and does not sample the table.

[The bit impact example](../compiler/bit-impact.ax) replays the
[axlang.dev experiment](https://axlang.dev/#ideas) on 16, 18, 25 and 59.

```sh
axiomc compile --project . compiler/bit-impact.ax > impact.s
cc impact.s -o impact
./impact
```

Each row gives the zero-based bit number followed by the largest
absolute change across those inputs. The columns correspond to a
single flip before capping, before rounding and after rounding.
For bit 7 the changes are 48, 128 and 128. This measures the stated
calculation only. It says nothing about how often faults occur.

## Guard one effect

The Rust core calls `protect` and `decodeWord` generated from
[the Axiom library](../compiler/reliability.ax). The nine-byte codec
uses no allocation or OS APIs. The host retains its unsigned ticket API. A host can protect a 64-bit word with eight check bits:

1. Encode trusted data with `ProtectedWord::encode` before storage/transfer.
2. Decode and correct at most one flipped bit with `dispatch_checked`.
3. Apply the caller's input constraints to the corrected word.
4. Call the backend once, only if both checks pass.

For example, if a stored temperature setting of 17 has a single bit flipped,
the backend receives 17 after correction and validation. If two bits flip
in that codeword, the backend is not called. The returned integrity status
distinguishes a clean input from a corrected one.

This is a software SECDED primitive, not system-wide ECC or authentication.
It can miss or miscorrect some patterns of three or more faults. It cannot
catch corruption before encoding, after decoding or within the decoder. The
nine bytes must be read as one coherent snapshot: storage, memory mapping,
ownership, atomic commits and device permissions are the embedding host's
responsibility. Protect and validate any state outside the payload, including
the target and expected generation, separately.

A backend error does not imply that nothing happened. The checked dispatch
does not retry, roll back an effect, or guarantee exactly-once execution across
calls. A device or service integration must define receipts, idempotency and
compensation where it needs them. These host primitives and checked distributions do not add executable
effect or probability syntax to Axiom and do not add a bare-metal compiler
target.
