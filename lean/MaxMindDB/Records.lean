import MaxMindDB.Bytes
import MaxMindDB.Lookup

/-!
The bytes of a search tree node: "Node Layout" of the specification.

A node has a left record and a right record. For 24 and 32 bit records, each
record is a big-endian number of 3 or 4 bytes. For 28 bit records, the node has
7 bytes. The middle byte holds the high 4 bits of the left record in its high
half, and the high 4 bits of the right record in its low half.
-/
namespace MaxMindDB

/-- The bytes of a node with the given records. This is what a writer does. -/
def encodeNode (recordSize left right : Nat) : Bytes :=
  if recordSize = 24 then toBEFixed 3 left ++ toBEFixed 3 right
  else if recordSize = 28 then
    toBEFixed 3 (left % 2 ^ 24) ++
      [UInt8.ofNat (left / 2 ^ 24 * 16 + right / 2 ^ 24)] ++
      toBEFixed 3 (right % 2 ^ 24)
  else toBEFixed 4 left ++ toBEFixed 4 right

/-- The left record and the right record of a node. This is what a reader
    does. -/
def decodeNode (recordSize : Nat) (bs : Bytes) : Nat × Nat :=
  if recordSize = 24 then (fromBE (bs.take 3), fromBE ((bs.drop 3).take 3))
  else if recordSize = 28 then
    let middle := (bs.getD 3 0).toNat
    (middle / 16 * 2 ^ 24 + fromBE (bs.take 3),
     middle % 16 * 2 ^ 24 + fromBE ((bs.drop 4).take 3))
  else (fromBE (bs.take 4), fromBE ((bs.drop 4).take 4))

/-- A node has `recordSize * 2 / 8` bytes. -/
theorem encodeNode_length (recordSize left right : Nat)
    (hsize : recordSize = 24 ∨ recordSize = 28 ∨ recordSize = 32) :
    (encodeNode recordSize left right).length = recordSize * 2 / 8 := by
  rcases hsize with h | h | h <;> subst h <;> simp [encodeNode, toBEFixed_length]

theorem take_append_len (a b : Bytes) (k : Nat) (h : a.length = k) :
    (a ++ b).take k = a := by
  subst h; simp

theorem drop_append_len (a b : Bytes) (k : Nat) (h : a.length = k) :
    (a ++ b).drop k = b := by
  subst h; simp

theorem take_len (a : Bytes) (k : Nat) (h : a.length = k) : a.take k = a := by
  subst h; simp

/-- A reader gets back the two records that a writer stored, for each pair of
    records that fits the record size. -/
theorem decodeNode_encodeNode (recordSize left right : Nat)
    (hsize : recordSize = 24 ∨ recordSize = 28 ∨ recordSize = 32)
    (hleft : left < 2 ^ recordSize) (hright : right < 2 ^ recordSize) :
    decodeNode recordSize (encodeNode recordSize left right) = (left, right) := by
  rcases hsize with h | h | h <;> subst h
  · have hl : left < 256 ^ 3 := by omega
    have hr : right < 256 ^ 3 := by omega
    simp only [decodeNode, encodeNode, ↓reduceIte]
    rw [take_append_len _ _ 3 (toBEFixed_length 3 left),
      drop_append_len _ _ 3 (toBEFixed_length 3 left),
      take_len _ 3 (toBEFixed_length 3 right),
      fromBE_toBEFixed _ _ hl, fromBE_toBEFixed _ _ hr]
  · have hl : left % 2 ^ 24 < 256 ^ 3 := by omega
    have hr : right % 2 ^ 24 < 256 ^ 3 := by omega
    generalize hm : UInt8.ofNat (left / 2 ^ 24 * 16 + right / 2 ^ 24) = middle
    have hmid : middle.toNat = left / 2 ^ 24 * 16 + right / 2 ^ 24 := by
      rw [← hm, UInt8.toNat_ofNat']
      omega
    have hlen := toBEFixed_length 3 (left % 2 ^ 24)
    simp only [decodeNode, encodeNode, hm, (by decide : ¬ (28 = 24)), ↓reduceIte,
      List.append_assoc, List.singleton_append]
    have hget : (toBEFixed 3 (left % 2 ^ 24) ++ middle :: toBEFixed 3 (right % 2 ^ 24)).getD 3 0
        = middle := by
      rw [List.getD_eq_getElem?_getD, List.getElem?_append_right (by omega)]
      simp [hlen]
    have hdrop : (toBEFixed 3 (left % 2 ^ 24) ++ middle :: toBEFixed 3 (right % 2 ^ 24)).drop 4
        = toBEFixed 3 (right % 2 ^ 24) := by
      have happend : toBEFixed 3 (left % 2 ^ 24) ++ middle :: toBEFixed 3 (right % 2 ^ 24) =
          (toBEFixed 3 (left % 2 ^ 24) ++ [middle]) ++ toBEFixed 3 (right % 2 ^ 24) := by
        simp
      rw [happend]
      exact drop_append_len _ _ 4 (by simp [hlen])
    rw [take_append_len _ _ 3 hlen, hget, hdrop,
      take_len _ 3 (toBEFixed_length 3 (right % 2 ^ 24)),
      fromBE_toBEFixed _ _ hl, fromBE_toBEFixed _ _ hr, hmid]
    congr 1 <;> omega
  · have hl : left < 256 ^ 4 := by omega
    have hr : right < 256 ^ 4 := by omega
    simp only [decodeNode, encodeNode, (by decide : ¬ (32 = 24)), (by decide : ¬ (32 = 28)),
      ↓reduceIte]
    rw [take_append_len _ _ 4 (toBEFixed_length 4 left),
      drop_append_len _ _ 4 (toBEFixed_length 4 left),
      take_len _ 4 (toBEFixed_length 4 right),
      fromBE_toBEFixed _ _ hl, fromBE_toBEFixed _ _ hr]

/-- The records of a search tree that is stored in `tree`. -/
def readTree (recordSize : Nat) (tree : ByteArray) : ReadNode := fun node right =>
  let nodeBytes := recordSize * 2 / 8
  let bs := (tree.extract (nodeBytes * node) (nodeBytes * node + nodeBytes)).toList
  let records := decodeNode recordSize bs
  if right then records.2 else records.1

/-! ## Examples -/

-- 28 bits. The middle byte is 0xab: 0xa goes to the left record and 0xb goes
-- to the right record.
example : decodeNode 28 [0x12, 0x34, 0x56, 0xab, 0x78, 0x9a, 0xbc] =
    (0xa123456, 0xb789abc) := by decide
example : decodeNode 24 [0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc] = (0x123456, 0x789abc) := by
  decide
example : decodeNode 32 [0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0] =
    (0x12345678, 0x9abcdef0) := by decide

end MaxMindDB
