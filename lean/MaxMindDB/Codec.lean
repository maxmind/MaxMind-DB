import MaxMindDB.Bytes

/-!
The data field format without pointers: "Output Data Section" of the
specification. It has an encoder, a decoder, and a proof that the decoder
inverts the encoder for each well-formed value.

Pointers need random access to a section. They are not in this file.
-/
namespace MaxMindDB

/-! ## The control byte, the extended type byte and the size bytes -/

/-- The largest payload size or element count that a field can have. -/
def maxSize : Nat := 16843036

/-- Returns the low five bits of the control byte and the size bytes. -/
def encodeSize (size : Nat) : Nat × Bytes :=
  if size < 29 then (size, [])
  else if size < 285 then (29, toBEFixed 1 (size - 29))
  else if size < 65821 then (30, toBEFixed 2 (size - 285))
  else (31, toBEFixed 3 (size - 65821))

/-- The size rule from "Payload Size" in the spec. -/
def decodeSize (s5 : Nat) (rest : Bytes) : Option (Nat × Bytes) :=
  if s5 < 29 then some (s5, rest)
  else
    let base := if s5 = 29 then 29 else if s5 = 30 then 285 else 65821
    match takeN (s5 - 28) rest with
    | none => none
    | some (bs, r) => some (base + fromBE bs, r)

theorem encodeSize_lt (size : Nat) : (encodeSize size).1 < 32 := by
  unfold encodeSize
  split <;> (try split) <;> (try split) <;> simp <;> omega

theorem decodeSize_encodeSize (size : Nat) (rest : Bytes) (h : size ≤ maxSize) :
    decodeSize (encodeSize size).1 ((encodeSize size).2 ++ rest) = some (size, rest) := by
  unfold maxSize at h
  unfold encodeSize
  by_cases h1 : size < 29
  · simp [h1, decodeSize]
  · by_cases h2 : size < 285
    · have hb : size - 29 < 256 ^ 1 := by omega
      simp [h1, h2, decodeSize, takeN_append _ _ _ (toBEFixed_length 1 _),
        fromBE_toBEFixed _ _ hb]
      omega
    · by_cases h3 : size < 65821
      · have hb : size - 285 < 256 ^ 2 := by omega
        simp [h1, h2, h3, decodeSize, takeN_append _ _ _ (toBEFixed_length 2 _),
          fromBE_toBEFixed _ _ hb]
        omega
      · have hb : size - 65821 < 256 ^ 3 := by omega
        simp [h1, h2, h3, decodeSize, takeN_append _ _ _ (toBEFixed_length 3 _),
          fromBE_toBEFixed _ _ hb]
        omega

/-- Each size has exactly one encoding that the decoder accepts from the
    encoder. The four ranges in the spec do not overlap. -/
theorem encodeSize_injective (a b : Nat) (ha : a ≤ maxSize) (hb : b ≤ maxSize)
    (h : encodeSize a = encodeSize b) : a = b := by
  have h1 := decodeSize_encodeSize a [] ha
  have h2 := decodeSize_encodeSize b [] hb
  rw [h] at h1
  rw [h1] at h2
  simpa using h2

/-- The type number from the control byte and, for an extended type, from
    the byte after it. Types 1 to 7 fit in the control byte. -/
def decodeType (c : UInt8) (rest : Bytes) : Option (Nat × Bytes) :=
  if c.toNat / 32 = 0 then
    match rest with
    | [] => none
    | e :: r => if 1 ≤ e.toNat ∧ e.toNat ≤ 8 then some (7 + e.toNat, r) else none
  else some (c.toNat / 32, rest)

/-- `ty` is the type number from the spec, 1 to 15. The extended type byte
    comes before the size bytes. -/
def encodeHeader (ty size : Nat) : Bytes :=
  if ty < 8 then UInt8.ofNat (ty * 32 + (encodeSize size).1) :: (encodeSize size).2
  else UInt8.ofNat (encodeSize size).1 :: UInt8.ofNat (ty - 7) :: (encodeSize size).2

/-- Returns the type number, the size, and the bytes after the header. -/
def decodeHeader : Bytes → Option (Nat × Nat × Bytes)
  | [] => none
  | c :: rest =>
    match decodeType c rest with
    | none => none
    | some (ty, rest) =>
      match decodeSize (c.toNat % 32) rest with
      | none => none
      | some (size, rest) => some (ty, size, rest)

theorem decodeHeader_encodeHeader (ty size : Nat) (rest : Bytes)
    (hty : 1 ≤ ty ∧ ty ≤ 15) (hsize : size ≤ maxSize) :
    decodeHeader (encodeHeader ty size ++ rest) = some (ty, size, rest) := by
  have hs := encodeSize_lt size
  have hd := decodeSize_encodeSize size rest hsize
  unfold encodeHeader
  by_cases h8 : ty < 8
  · have e1 : (ty * 32 + (encodeSize size).1) % 256 / 32 = ty := by omega
    have e2 : (ty * 32 + (encodeSize size).1) % 256 % 32 = (encodeSize size).1 := by omega
    have e3 : ty ≠ 0 := by omega
    simp [h8, decodeHeader, decodeType, e1, e2, e3, hd]
  · have e1 : (encodeSize size).1 % 256 / 32 = 0 := by omega
    have e2 : (encodeSize size).1 % 256 % 32 = (encodeSize size).1 := by omega
    have e3 : (ty - 7) % 256 = ty - 7 := by omega
    have e4 : 1 ≤ ty - 7 ∧ ty - 7 ≤ 8 := by omega
    have e5 : 7 + (ty - 7) = ty := by omega
    simp [h8, decodeHeader, decodeType, e1, e2, e3, e4, e5, hd]

/-! ## Values -/

inductive UIntKind where
  | u16 | u32 | u64 | u128
  deriving DecidableEq, Repr

def UIntKind.type : UIntKind → Nat
  | .u16 => 5 | .u32 => 6 | .u64 => 9 | .u128 => 10

def UIntKind.maxBytes : UIntKind → Nat
  | .u16 => 2 | .u32 => 4 | .u64 => 8 | .u128 => 16

mutual
  /-- A decoded value. A double or a float is its IEEE-754 bit pattern. -/
  inductive Value where
    | str (s : Bytes)
    | bytes (b : Bytes)
    | uint (k : UIntKind) (n : Nat)
    | int32 (n : Int)
    | double (bits : Nat)
    | float (bits : Nat)
    | bool (b : Bool)
    | map (ps : Pairs)
    | array (vs : Values)
  inductive Values where
    | nil
    | cons (v : Value) (vs : Values)
  /-- Map entries in file order. Each key is a string. -/
  inductive Pairs where
    | nil
    | cons (k : Bytes) (v : Value) (ps : Pairs)
end

def Values.length : Values → Nat
  | .nil => 0
  | .cons _ vs => vs.length + 1

def Pairs.length : Pairs → Nat
  | .nil => 0
  | .cons _ _ ps => ps.length + 1

mutual
  def encode : Value → Bytes
    | .str s => encodeHeader 2 s.length ++ s
    | .bytes b => encodeHeader 4 b.length ++ b
    | .uint k n => encodeHeader k.type (toBE n).length ++ toBE n
    | .int32 n =>
      if 0 ≤ n then encodeHeader 8 (toBE n.toNat).length ++ toBE n.toNat
      else encodeHeader 8 4 ++ toBEFixed 4 (n + 2 ^ 32).toNat
    | .double bits => encodeHeader 3 8 ++ toBEFixed 8 bits
    | .float bits => encodeHeader 15 4 ++ toBEFixed 4 bits
    | .bool b => encodeHeader 14 (if b then 1 else 0)
    | .map ps => encodeHeader 7 ps.length ++ encodePairs ps
    | .array vs => encodeHeader 11 vs.length ++ encodeValues vs
  def encodeValues : Values → Bytes
    | .nil => []
    | .cons v vs => encode v ++ encodeValues vs
  def encodePairs : Pairs → Bytes
    | .nil => []
    | .cons k v ps => encodeHeader 2 k.length ++ k ++ encode v ++ encodePairs ps
end

/-- Decodes a field that has a payload of `size` bytes. -/
def decodeScalar (ty size : Nat) (p : Bytes) : Option Value :=
  if ty = 2 then some (.str p)
  else if ty = 4 then some (.bytes p)
  else if ty = 5 then if size ≤ 2 then some (.uint .u16 (fromBE p)) else none
  else if ty = 6 then if size ≤ 4 then some (.uint .u32 (fromBE p)) else none
  else if ty = 9 then if size ≤ 8 then some (.uint .u64 (fromBE p)) else none
  else if ty = 10 then if size ≤ 16 then some (.uint .u128 (fromBE p)) else none
  else if ty = 8 then
    if size ≤ 4 then
      some (.int32 (if size = 4 ∧ 2 ^ 31 ≤ fromBE p then (fromBE p : Int) - 2 ^ 32
                    else (fromBE p : Int)))
    else none
  else if ty = 3 then if size = 8 then some (.double (fromBE p)) else none
  else if ty = 15 then if size = 4 then some (.float (fromBE p)) else none
  else none  -- a pointer (1), or the deprecated types 12 and 13

mutual
  /-- `fuel` bounds the recursion. Returns the value and the bytes after it. -/
  def decode : Nat → Bytes → Option (Value × Bytes)
    | 0, _ => none
    | fuel + 1, input =>
      match decodeHeader input with
      | none => none
      | some (ty, size, rest) =>
        if ty = 7 then
          match decodePairs fuel size rest with
          | none => none
          | some (ps, r) => some (.map ps, r)
        else if ty = 11 then
          match decodeValues fuel size rest with
          | none => none
          | some (vs, r) => some (.array vs, r)
        else if ty = 14 then
          if size = 0 then some (.bool false, rest)
          else if size = 1 then some (.bool true, rest)
          else none
        else
          match takeN size rest with
          | none => none
          | some (p, r) =>
            match decodeScalar ty size p with
            | none => none
            | some v => some (v, r)
  def decodeValues : Nat → Nat → Bytes → Option (Values × Bytes)
    | _, 0, input => some (.nil, input)
    | 0, _ + 1, _ => none
    | fuel + 1, n + 1, input =>
      match decode fuel input with
      | none => none
      | some (v, r) =>
        match decodeValues fuel n r with
        | none => none
        | some (vs, r) => some (.cons v vs, r)
  def decodePairs : Nat → Nat → Bytes → Option (Pairs × Bytes)
    | _, 0, input => some (.nil, input)
    | 0, _ + 1, _ => none
    | fuel + 1, n + 1, input =>
      match decodeHeader input with
      | none => none
      | some (ty, klen, r) =>
        if ty = 2 then
          match takeN klen r with
          | none => none
          | some (k, r) =>
            match decode fuel r with
            | none => none
            | some (v, r) =>
              match decodePairs fuel n r with
              | none => none
              | some (ps, r) => some (.cons k v ps, r)
        else none
end

mutual
  /-- The values that the format can hold. -/
  def Value.WF : Value → Prop
    | .str s => s.length ≤ maxSize
    | .bytes b => b.length ≤ maxSize
    | .uint k n => n < 256 ^ k.maxBytes
    | .int32 n => -2 ^ 31 ≤ n ∧ n < 2 ^ 31
    | .double bits => bits < 256 ^ 8
    | .float bits => bits < 256 ^ 4
    | .bool _ => True
    | .map ps => ps.length ≤ maxSize ∧ ps.WF
    | .array vs => vs.length ≤ maxSize ∧ vs.WF
  def Values.WF : Values → Prop
    | .nil => True
    | .cons v vs => v.WF ∧ vs.WF
  def Pairs.WF : Pairs → Prop
    | .nil => True
    | .cons k v ps => k.length ≤ maxSize ∧ v.WF ∧ ps.WF
end

mutual
  /-- Fuel that is sufficient to decode the value. -/
  def Value.fuel : Value → Nat
    | .map ps => ps.fuel + 1
    | .array vs => vs.fuel + 1
    | _ => 1
  def Values.fuel : Values → Nat
    | .nil => 0
    | .cons v vs => v.fuel + vs.fuel + 1
  def Pairs.fuel : Pairs → Nat
    | .nil => 0
    | .cons _ v ps => v.fuel + ps.fuel + 1
end

/-! ## The decoder inverts the encoder -/

theorem maxBytes_le (k : UIntKind) : k.maxBytes ≤ 16 := by cases k <;> decide

theorem type_range (k : UIntKind) : 1 ≤ k.type ∧ k.type ≤ 15 := by cases k <;> decide

theorem decodeScalar_uint (k : UIntKind) (n : Nat) (h : n < 256 ^ k.maxBytes) :
    decodeScalar k.type (toBE n).length (toBE n) = some (.uint k n) := by
  have hl := toBE_length k.maxBytes n h
  cases k <;> simp [UIntKind.type, UIntKind.maxBytes, decodeScalar, fromBE_toBE] at hl ⊢ <;>
    omega

mutual
  theorem decode_encode : ∀ (v : Value) (fuel : Nat) (rest : Bytes),
      v.WF → v.fuel ≤ fuel → decode fuel (encode v ++ rest) = some (v, rest)
    | .str s, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        have hh := decodeHeader_encodeHeader 2 s.length (s ++ rest) (by decide) hwf
        simp [encode, decode, hh, takeN_append, decodeScalar]
    | .bytes b, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        have hh := decodeHeader_encodeHeader 4 b.length (b ++ rest) (by decide) hwf
        simp [encode, decode, hh, takeN_append, decodeScalar]
    | .uint k n, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        have hl := toBE_length k.maxBytes n hwf
        have hk := maxBytes_le k
        have hs : (toBE n).length ≤ maxSize := by unfold maxSize; omega
        have ht : k.type ≠ 7 ∧ k.type ≠ 11 ∧ k.type ≠ 14 := by cases k <;> decide
        have hh := decodeHeader_encodeHeader k.type (toBE n).length (toBE n ++ rest)
          (type_range k) hs
        simp [encode, decode, hh, takeN_append, decodeScalar_uint k n hwf, ht]
    | .int32 n, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        by_cases hn : 0 ≤ n
        · have hb : n.toNat < 256 ^ 4 := by omega
          have hl := toBE_length 4 n.toNat hb
          have hs : (toBE n.toNat).length ≤ maxSize := by unfold maxSize; omega
          have hh := decodeHeader_encodeHeader 8 (toBE n.toNat).length (toBE n.toNat ++ rest)
            (by decide) hs
          simp [encode, decode, hn, hh, takeN_append, decodeScalar, fromBE_toBE, hl]
          omega
        · generalize hm : (n + 2 ^ 32).toNat = m
          have hb : m < 256 ^ 4 := by omega
          have hh := decodeHeader_encodeHeader 8 4 (toBEFixed 4 m ++ rest) (by decide)
            (by decide)
          have he : encode (.int32 n) = encodeHeader 8 4 ++ toBEFixed 4 m := by
            rw [encode]
            simp only [hn, ↓reduceIte, hm]
          rw [he]
          simp [decode, hh, takeN_append _ _ _ (toBEFixed_length 4 _), decodeScalar,
            fromBE_toBEFixed _ _ hb]
          omega
    | .double bits, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        have hh := decodeHeader_encodeHeader 3 8 (toBEFixed 8 bits ++ rest) (by decide)
          (by decide)
        simp [encode, decode, hh, takeN_append _ _ _ (toBEFixed_length 8 _), decodeScalar,
          fromBE_toBEFixed _ _ hwf]
    | .float bits, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        have hh := decodeHeader_encodeHeader 15 4 (toBEFixed 4 bits ++ rest) (by decide)
          (by decide)
        simp [encode, decode, hh, takeN_append _ _ _ (toBEFixed_length 4 _), decodeScalar,
          fromBE_toBEFixed _ _ hwf]
    | .bool b, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        have h0 := decodeHeader_encodeHeader 14 0 rest (by decide) (by decide)
        have h1 := decodeHeader_encodeHeader 14 1 rest (by decide) (by decide)
        cases b <;> simp [encode, decode, h0, h1]
    | .map ps, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        simp only [Value.fuel] at hf
        have ih := decodePairs_encode ps f rest hwf.2 (by omega)
        have hh := decodeHeader_encodeHeader 7 ps.length (encodePairs ps ++ rest)
          (by decide) hwf.1
        simp [encode, decode, hh, ih]
    | .array vs, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Value.fuel] at hf
      | succ f =>
        simp only [Value.WF] at hwf
        simp only [Value.fuel] at hf
        have ih := decodeValues_encode vs f rest hwf.2 (by omega)
        have hh := decodeHeader_encodeHeader 11 vs.length (encodeValues vs ++ rest)
          (by decide) hwf.1
        simp [encode, decode, hh, ih]
  theorem decodeValues_encode : ∀ (vs : Values) (fuel : Nat) (rest : Bytes),
      vs.WF → vs.fuel ≤ fuel →
      decodeValues fuel vs.length (encodeValues vs ++ rest) = some (vs, rest)
    | .nil, fuel, rest, _, _ => by
      cases fuel <;> simp [Values.length, encodeValues, decodeValues]
    | .cons v vs, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Values.fuel] at hf
      | succ f =>
        simp only [Values.WF] at hwf
        simp only [Values.fuel] at hf
        have ih1 := decode_encode v f (encodeValues vs ++ rest) hwf.1 (by omega)
        have ih2 := decodeValues_encode vs f rest hwf.2 (by omega)
        simp [Values.length, encodeValues, decodeValues, ih1, ih2]
  theorem decodePairs_encode : ∀ (ps : Pairs) (fuel : Nat) (rest : Bytes),
      ps.WF → ps.fuel ≤ fuel →
      decodePairs fuel ps.length (encodePairs ps ++ rest) = some (ps, rest)
    | .nil, fuel, rest, _, _ => by
      cases fuel <;> simp [Pairs.length, encodePairs, decodePairs]
    | .cons k v ps, fuel, rest, hwf, hf => by
      cases fuel with
      | zero => simp [Pairs.fuel] at hf
      | succ f =>
        simp only [Pairs.WF] at hwf
        simp only [Pairs.fuel] at hf
        have ih1 := decode_encode v f (encodePairs ps ++ rest) hwf.2.1 (by omega)
        have ih2 := decodePairs_encode ps f rest hwf.2.2 (by omega)
        have hh := decodeHeader_encodeHeader 2 k.length
          (k ++ (encode v ++ (encodePairs ps ++ rest))) (by decide) hwf.1
        simp [Pairs.length, encodePairs, decodePairs, hh, takeN_append, ih1, ih2]
end

/-- The main result. Each well-formed value decodes to itself, and the
    decoder consumes exactly the bytes that the encoder wrote. -/
theorem roundtrip (v : Value) (h : v.WF) : decode v.fuel (encode v) = some (v, []) := by
  simpa using decode_encode v v.fuel [] h (Nat.le_refl _)

/-! ## Examples from the spec text

A round trip does not show that the definitions agree with the spec. An
encoder and a decoder with the same wrong constant also round-trip. These
examples tie the definitions to the byte sequences in the spec. -/

-- "01011101 00110011 UTF-8 string - 80 bytes long"
example : decodeHeader [0x5d, 0x33] = some (2, 80, []) := by decide
-- "01011110 00110011 00110011 UTF-8 string - 13,392 bytes long"
example : decodeHeader [0x5e, 0x33, 0x33] = some (2, 13392, []) := by decide
-- "01011111 00110011 00110011 00110011 UTF-8 string - 3,421,264 bytes long"
example : decodeHeader [0x5f, 0x33, 0x33, 0x33] = some (2, 3421264, []) := by decide
-- "00000011 00000011 unsigned 128-bit int - 3 bytes long"
example : decodeHeader [0x03, 0x03] = some (10, 3, []) := by decide
-- "000XXXXX 00000100 array"
example : decodeHeader [0x00, 0x04] = some (11, 0, []) := by decide
-- "the maximum payload size for a single field is 16,843,036 bytes"
example : decodeHeader [0x5f, 0xff, 0xff, 0xff] = some (2, maxSize, []) := by decide
-- An extended type byte of 0 or of more than 8 has no meaning.
example : decodeHeader [0x00, 0x00] = none := by decide
example : decodeHeader [0x00, 0x09] = none := by decide
-- A signed integer of fewer than 4 bytes is positive.
example : decode 1 [0x03, 0x01, 0xff, 0xff, 0xff] = some (.int32 16777215, []) := by rfl
example : decode 1 [0x04, 0x01, 0xff, 0xff, 0xff, 0xff] = some (.int32 (-1), []) := by rfl

end MaxMindDB
