import Axiom.NativeCompiler

/-!
# From a Text index to read-only bytes

`compiler/text.ax` emits a table of offsets relative to AxTexts. Each
destination holds an eight-byte length followed by the actual bytes.
The loader contract specifies the immutable contents and allocation
bounds. Under this contract the two target address calculations agree
with lookup in the literal list. This does not prove the interner,
the object format, UTF-8 validity or an implementation of the loader.
-/

namespace Axiom.Native.Text

structure Entry where
  offset : Nat
  bytes : Bytes

structure Table where
  base : Word
  entries : List Entry
  count : entries.length ≤ 8192
  words : Nat → Word
  bytes : Nat → BitVec 8
  tableFits : base.toNat + entries.length * 8 ≤ 2^64
  entryAt : ∀ i : Fin entries.length,
    words (base.toNat + i.val * 8) = BitVec.ofNat 64 entries[i.val].offset
  literalFits : ∀ i : Fin entries.length,
    base.toNat + entries[i.val].offset + 8 + entries[i.val].bytes.length ≤ 2^64
  lengthFits : ∀ i : Fin entries.length, entries[i.val].bytes.length ≤ 2^63
  lengthAt : ∀ i : Fin entries.length,
    words (base.toNat + entries[i.val].offset) = BitVec.ofNat 64 entries[i.val].bytes.length
  byteAt : ∀ i : Fin entries.length, ∀ j : Fin entries[i.val].bytes.length,
    bytes (base.toNat + entries[i.val].offset + 8 + j.val) = entries[i.val].bytes[j.val]

def lookup (t : Table) (target : Target) (id : Word) : Option Word :=
  if id ≥ BitVec.ofNat 64 t.entries.length then none else
    let position := match target with
      | .arm64 => t.base + (id <<< 3)
      | .x86_64 => t.base + id * 8#64
    some (t.base + t.words position.toNat)

def loadByte (t : Table) (target : Target) (id index : Word) : Option Word :=
  match lookup t target id with
  | none => none
  | some p =>
    if index ≥ t.words p.toNat then none else
      some ((t.bytes (p + 8#64 + index).toNat).zeroExtend 64)

/-- The unsigned index check must succeed before the offset is read.
Each byte of that offset is allocated and neither target can wrap. -/
theorem table_address (t : Table) (id : Word) (ok : id.toNat < t.entries.length)
    (b : Fin 8) :
    (t.base + id * 8#64).toNat = t.base.toNat + id.toNat * 8 ∧
    (t.base + (id <<< 3)).toNat = t.base.toNat + id.toNat * 8 ∧
    t.base.toNat + id.toNat * 8 + b.val < t.base.toNat + t.entries.length * 8 ∧
    t.base.toNat + id.toNat * 8 + b.val < 2^64 := by
  have := t.tableFits
  have mult : id.toNat * 8 < 2^64 := by omega
  have plus : t.base.toNat + id.toNat * 8 < 2^64 := by omega
  simp only [BitVec.toNat_add, BitVec.toNat_mul, show (8#64).toNat = 8 by decide,
    BitVec.toNat_shiftLeft, Nat.shiftLeft_eq, show 2^3 = 8 by decide,
    Nat.mod_eq_of_lt mult, Nat.mod_eq_of_lt plus, true_and]
  omega

theorem index_exact (t : Table) (target : Target) (id : Word) :
    (lookup t target id).map BitVec.toNat =
      if ok : id.toNat < t.entries.length
      then some (t.base.toNat + t.entries[id.toNat].offset)
      else none := by
  have := t.count
  rw [lookup.eq_def]
  simp only [ge_iff_le, BitVec.le_def, BitVec.toNat_ofNat, Nat.mod_eq_of_lt
    (show t.entries.length < 2^64 by omega)]
  split
  · next miss => rw [dif_neg (by omega)]; rfl
  · next guard =>
    have ok : id.toNat < t.entries.length := by omega
    have address := table_address t id ok 0
    have tableEntry := t.entryAt ⟨id.toNat, ok⟩
    have room := t.literalFits ⟨id.toNat, ok⟩
    simp only at tableEntry room
    have offset : t.entries[id.toNat].offset < 2^64 := by omega
    have base : t.base.toNat + t.entries[id.toNat].offset < 2^64 := by omega
    rw [dif_pos ok]
    cases target <;> simp only [Option.map_some, address.1, address.2.1, tableEntry] <;>
      rw [BitVec.toNat_add, BitVec.toNat_ofNat, Nat.mod_eq_of_lt offset, Nat.mod_eq_of_lt base]

theorem text_exact (t : Table) (target : Target) (id index : Word) :
    loadByte t target id index =
      (signedAt t.entries id).bind fun e => byteValue e.bytes index := by
  have := t.count
  have loc := index_exact t target id
  rw [unsigned_index t.entries (by omega), loadByte]
  cases h : lookup t target id with
  | none =>
    rw [h] at loc
    by_cases ok : id.toNat < t.entries.length
    · rw [dif_pos ok] at loc; contradiction
    · rw [dif_neg ok]; rfl
  | some p =>
    rw [h, Option.map_some] at loc
    by_cases ok : id.toNat < t.entries.length
    · rw [dif_pos ok, Option.some.injEq] at loc
      rw [dif_pos ok]
      have length := t.lengthAt ⟨id.toNat, ok⟩
      have room := t.literalFits ⟨id.toNat, ok⟩
      have short := t.lengthFits ⟨id.toNat, ok⟩
      simp only at length room short
      simp only [Option.bind_some, loc, length, ge_iff_le, BitVec.le_def, BitVec.toNat_ofNat,
        Nat.mod_eq_of_lt (show t.entries[id.toNat].bytes.length < 2^64 by omega),
        ← literal_access t.entries[id.toNat].bytes short, byteLoad]
      split
      · next miss => rw [dif_neg (by omega)]
      · next hit =>
        have valid : index.toNat < t.entries[id.toNat].bytes.length := by omega
        have read := t.byteAt ⟨id.toNat, ok⟩ ⟨index.toNat, valid⟩
        simp only at read
        have header : p.toNat + 8 < 2^64 := by omega
        have item : p.toNat + 8 + index.toNat < 2^64 := by omega
        rw [dif_pos valid, BitVec.toNat_add, BitVec.toNat_add, show (8#64).toNat = 8 by decide,
          Nat.mod_eq_of_lt header, Nat.mod_eq_of_lt item, loc, read]
    · rw [dif_neg ok] at loc; contradiction

end Axiom.Native.Text
