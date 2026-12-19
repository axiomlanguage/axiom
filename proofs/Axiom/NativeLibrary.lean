import Axiom.NativeMemory

/-!
# The copy loop in the embedded library reader

The model starts at an extracted token. A literal includes the single
tilde represented by two tildes. A run is admitted only on a byte
comparison in the source, even if two hash keys coincide. The generator's
choice of tokens, the literal parser and calls to the host are separate.
-/

namespace Axiom.Native.Library

/-- Decoding subtracts 40 from each printable digit. -/
theorem digits (distance size : Nat) (d : 1 ≤ distance ∧ distance ≤ 4096)
    (n : 5 ≤ size ∧ size ≤ 68) :
    let hi := 40 + (distance - 1) / 64
    let lo := 40 + (distance - 1) % 64
    let count := 40 + (size - 5)
    40 ≤ hi ∧ hi < 104 ∧ 40 ≤ lo ∧ lo < 104 ∧ 40 ≤ count ∧ count < 104 ∧
    (hi - 40) * 64 + (lo - 40) + 1 = distance ∧ count - 40 + 5 = size := by
  dsimp
  omega

/-- The history and lookahead fit at once, even across a ring wrap. -/
theorem window (i early later : Nat) (inWindow : i ≤ early + 4096 ∧ later < i + 68)
    (apart : early < later) : early % 8192 ≠ later % 8192 := by omega

/-- Every read belongs to this module's initialized prefix. The last
three cells after the reconstructed bytes are reserved for sentinels. -/
theorem addresses {first pos hi lo size k : Nat} (start : 1 ≤ first)
    (valid : hi < 64 ∧ lo < 64 ∧ size < 64)
    (history : hi * 64 + lo + 1 ≤ pos - first)
    (space : pos + size + 5 ≤ 1939997) (step : k < size + 5) :
    let dist := hi * 64 + lo + 1
    1 ≤ dist ∧ dist ≤ 4096 ∧ first ≤ pos + k - dist ∧ pos + k - dist < pos + k ∧
    pos + k ≤ 1939996 ∧ pos + size + 5 + 2 < 1940000 := by
  dsimp
  omega

def copy (mem : Memory) (pos dist : Nat) : Nat → Memory
  | 0 => mem
  | n + 1 => copy (written mem pos (mem (pos - dist))) (pos + 1) dist n

def Same (source mem : Memory) (first pos : Nat) : Prop :=
  ∀ i, first ≤ i → i < pos → mem i = source i

private theorem advance {source mem : Memory} {first pos : Nat}
    (agree : Same source mem first pos) :
    Same source (written mem pos (source pos)) first (pos + 1) := by
  intro i lo hi
  by_cases eq : i = pos
  · simp [written, eq]
  · rw [written, if_neg eq]
    exact agree i lo (by omega)

/-- At the next read both the old prefix and all earlier iterations
are available. In particular the distance may be smaller than the run. -/
theorem copy_exact (source mem : Memory) (first pos dist n : Nat)
    (agree : Same source mem first pos) (history : 0 < dist ∧ first + dist ≤ pos)
    (matched : ∀ i, pos ≤ i → i < pos + n → source (i - dist) = source i) :
    Same source (copy mem pos dist n) first (pos + n) ∧
    ∀ i, i < pos ∨ pos + n ≤ i → copy mem pos dist n i = mem i := by
  induction n generalizing mem pos with
  | zero => exact ⟨agree, fun _ _ => rfl⟩
  | succ n ih =>
    rw [copy, agree _ (by omega) (by omega), matched pos (Nat.le_refl _) (by omega)]
    have step := ih _ (pos + 1) (advance agree) (by omega)
      (fun i lo hi => matched i (by omega) (by omega))
    refine ⟨by rw [show pos + n.succ = pos + 1 + n by omega]; exact step.1, ?_⟩
    intro i away
    rw [step.2 i (by omega), written, if_neg (by omega)]

inductive Token where
  | literal (b : Word)
  | run (distance size : Nat)

def Token.length : Token → Nat
  | .literal _ => 1
  | .run _ size => size

def Token.matches (source : Memory) (first pos : Nat) : Token → Prop
  | .literal b => b = source pos
  | .run d n => 1 ≤ d ∧ d ≤ 4096 ∧ first + d ≤ pos ∧ 5 ≤ n ∧ n ≤ 68 ∧
    ∀ i, pos ≤ i → i < pos + n → source (i - d) = source i

def Token.write (mem : Memory) (pos : Nat) : Token → Memory
  | .literal b => written mem pos b
  | .run d n => copy mem pos d n

def Valid (source : Memory) (first pos : Nat) : List Token → Prop
  | [] => pos ≤ 1939997
  | t :: ts => t.matches source first pos ∧ Valid source first (pos + t.length) ts

def decode (mem : Memory) (pos : Nat) : List Token → Memory
  | [] => mem
  | t :: ts => decode (t.write mem pos) (pos + t.length) ts

theorem recover (source mem : Memory) (first pos : Nat) (tokens : List Token)
    (ok : Valid source first pos tokens) (agree : Same source mem first pos) :
    let stop := pos + (tokens.map Token.length).sum
    stop ≤ 1939997 ∧ Same source (decode mem pos tokens) first stop ∧
    ∀ i, i < pos ∨ stop ≤ i → decode mem pos tokens i = mem i := by
  induction tokens generalizing mem pos with
  | nil => exact ⟨ok, agree, fun _ _ => rfl⟩
  | cons t rest ih =>
    rw [Valid] at ok
    have one : Same source (t.write mem pos) first (pos + t.length) ∧
        ∀ i, i < pos ∨ pos + t.length ≤ i → t.write mem pos i = mem i := by
      cases t with
      | literal b =>
        have eq : b = source pos := ok.1
        rw [eq]
        refine ⟨advance agree, ?_⟩
        intro i away
        simp only [Token.length] at away
        rw [Token.write, written, if_neg (by omega)]
      | run d n =>
        obtain ⟨lo, _, room, _, _, eq⟩ := ok.1
        exact copy_exact source mem first pos d n agree ⟨lo, room⟩ eq
    obtain ⟨fits, exactBytes, outside⟩ := ih _ _ ok.2 one.1
    simp only [List.map_cons, List.sum_cons, ← Nat.add_assoc, decode]
    refine ⟨fits, exactBytes, ?_⟩
    intro i away
    rw [outside i (by omega), one.2 i (by omega)]

end Axiom.Native.Library
