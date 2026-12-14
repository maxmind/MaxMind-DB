/-!
Big-endian numbers in lists of bytes. The search tree and the data section
both store numbers in this form.
-/
namespace MaxMindDB

abbrev Bytes := List UInt8

/-- The shortest big-endian form. Zero is the empty list. -/
def toBE (n : Nat) : Bytes :=
  if _h : n = 0 then [] else toBE (n / 256) ++ [UInt8.ofNat (n % 256)]
decreasing_by omega

def fromBE (bs : Bytes) : Nat :=
  bs.foldl (fun acc b => acc * 256 + b.toNat) 0

/-- A big-endian form of exactly `k` bytes. -/
def toBEFixed : Nat → Nat → Bytes
  | 0, _ => []
  | k + 1, n => toBEFixed k (n / 256) ++ [UInt8.ofNat (n % 256)]

theorem fromBE_snoc (bs : Bytes) (b : UInt8) :
    fromBE (bs ++ [b]) = fromBE bs * 256 + b.toNat := by
  simp [fromBE, List.foldl_append]

theorem fromBE_toBE (n : Nat) : fromBE (toBE n) = n := by
  induction n using Nat.strongRecOn with
  | _ n ih =>
    rw [toBE]
    split
    · simp [fromBE, *]
    · rw [fromBE_snoc, ih (n / 256) (by omega)]
      simp
      omega

theorem toBE_length (k n : Nat) (h : n < 256 ^ k) : (toBE n).length ≤ k := by
  induction k generalizing n with
  | zero =>
    have : n = 0 := by simpa using h
    subst this
    simp [toBE]
  | succ k ih =>
    rw [toBE]
    split
    · simp
    · have : n / 256 < 256 ^ k := by
        rw [Nat.pow_succ] at h
        exact Nat.div_lt_of_lt_mul (by omega)
      have := ih (n / 256) this
      simp
      omega

theorem toBEFixed_length (k n : Nat) : (toBEFixed k n).length = k := by
  induction k generalizing n with
  | zero => rfl
  | succ k ih => simp [toBEFixed, ih]

theorem fromBE_toBEFixed (k n : Nat) (h : n < 256 ^ k) :
    fromBE (toBEFixed k n) = n := by
  induction k generalizing n with
  | zero =>
    have : n = 0 := by simpa using h
    simp [toBEFixed, fromBE, this]
  | succ k ih =>
    have : n / 256 < 256 ^ k := by
      rw [Nat.pow_succ] at h
      exact Nat.div_lt_of_lt_mul (by omega)
    rw [toBEFixed, fromBE_snoc, ih _ this]
    simp
    omega

/-- Splits off the first `n` bytes. Fails if there are fewer than `n`. -/
def takeN (n : Nat) (bs : Bytes) : Option (Bytes × Bytes) :=
  if n ≤ bs.length then some (bs.take n, bs.drop n) else none

theorem takeN_append (p rest : Bytes) (n : Nat) (h : p.length = n) :
    takeN n (p ++ rest) = some (p, rest) := by
  subst h
  simp [takeN]

end MaxMindDB
