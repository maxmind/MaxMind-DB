import MaxMindDB.Section

/-!
The encoding of a pointer: "Pointers" of the specification. A writer can
store each offset below 2^32, and a reader gets that offset back.
-/
namespace MaxMindDB

/-- The shortest form of a pointer to `target`. The control byte has the type
    1 in its first three bits, then two size bits, then three bits of the
    value. -/
def encodePointer (target : Nat) : Bytes :=
  if target < 2048 then
    UInt8.ofNat (32 + target / 256) :: toBEFixed 1 (target % 256)
  else if target < 526336 then
    UInt8.ofNat (40 + (target - 2048) / 65536) :: toBEFixed 2 ((target - 2048) % 65536)
  else if target < 134744064 then
    UInt8.ofNat (48 + (target - 526336) / 16777216) ::
      toBEFixed 3 ((target - 526336) % 16777216)
  else UInt8.ofNat 56 :: toBEFixed 4 target

theorem listWindow_append (pre field rest : Bytes) (count : Nat) :
    listWindow (pre ++ field ++ rest) pre.length count = (field ++ rest).take count := by
  simp [listWindow]

/-- The header of a pointer field, when the bytes after the control byte are
    known. -/
theorem readHeader_pointer (pre rest raw : Bytes) (c : UInt8) (sizeBits : Nat)
    (hc : c.toNat / 32 = 1) (hsize : c.toNat / 8 % 4 = sizeBits)
    (hraw : raw.length = sizeBits + 1) :
    readHeader (listWindow (pre ++ (c :: raw) ++ rest)) pre.length =
      some (.pointer (pointerValue sizeBits (c.toNat % 8) (fromBE raw))
        (pre.length + sizeBits + 2)) := by
  have hbits : sizeBits < 4 := by omega
  have hwindow : ((c :: raw) ++ rest).take 5 = c :: (raw ++ rest.take (4 - raw.length)) := by
    simp [List.take_append, List.take_of_length_le (by omega : raw.length ≤ 4)]
  simp only [readHeader, listWindow_append, hwindow, hc, ↓reduceIte, hsize,
    takeN_append raw _ (sizeBits + 1) hraw]

/-- A reader gets back the offset that a writer stored in a pointer. -/
theorem readHeader_encodePointer (pre rest : Bytes) (target : Nat) (h : target < 2 ^ 32) :
    readHeader (listWindow (pre ++ encodePointer target ++ rest)) pre.length =
      some (.pointer target (pre.length + (encodePointer target).length)) := by
  unfold encodePointer
  by_cases h1 : target < 2048
  · have hc : (32 + target / 256) % 256 = 32 + target / 256 := by omega
    have hb : target % 256 < 256 ^ 1 := by omega
    simp only [h1, ↓reduceIte]
    rw [readHeader_pointer pre rest _ _ 0 (by simp [hc]; omega) (by simp [hc]; omega)
      (toBEFixed_length 1 _)]
    simp [pointerValue, fromBE_toBEFixed _ _ hb, toBEFixed_length, hc]
    omega
  · by_cases h2 : target < 526336
    · have hc : (40 + (target - 2048) / 65536) % 256 = 40 + (target - 2048) / 65536 := by omega
      have hb : (target - 2048) % 65536 < 256 ^ 2 := by omega
      simp only [h1, h2, ↓reduceIte]
      rw [readHeader_pointer pre rest _ _ 1 (by simp [hc]; omega) (by simp [hc]; omega)
        (toBEFixed_length 2 _)]
      simp [pointerValue, fromBE_toBEFixed _ _ hb, toBEFixed_length, hc]
      omega
    · by_cases h3 : target < 134744064
      · have hc : (48 + (target - 526336) / 16777216) % 256 =
            48 + (target - 526336) / 16777216 := by omega
        have hb : (target - 526336) % 16777216 < 256 ^ 3 := by omega
        simp only [h1, h2, h3, ↓reduceIte]
        rw [readHeader_pointer pre rest _ _ 2 (by simp [hc]; omega) (by simp [hc]; omega)
          (toBEFixed_length 3 _)]
        simp [pointerValue, fromBE_toBEFixed _ _ hb, toBEFixed_length, hc]
        omega
      · have hb : target < 256 ^ 4 := by omega
        simp only [h1, h2, h3, ↓reduceIte]
        rw [readHeader_pointer pre rest _ _ 3 (by decide) (by decide) (toBEFixed_length 4 _)]
        simp [pointerValue, fromBE_toBEFixed _ _ hb, toBEFixed_length]

/-! ## Examples from the specification and from the conformance cases -/

-- A pointer of two bytes holds a value up to 2047.
example : encodePointer 2047 = [0x27, 0xff] := by decide
-- A pointer of three bytes holds a value from 2048.
example : encodePointer 2048 = [0x28, 0x00, 0x00] := by decide
-- "a 27-bit value + 526336"
example : encodePointer 526336 = [0x30, 0x00, 0x00, 0x00] := by decide
-- "the last three bits of the control byte are ignored"
example : pointerValue 3 7 10 = 10 := by decide

end MaxMindDB
