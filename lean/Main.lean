import Lean.Data.Json
import MaxMindDB

/-!
`mmdb-model check <vectors.jsonl>` runs the lookup model on the conformance
vectors and reports each difference.

The code in this file has no proofs. It reads the files, finds the metadata,
and calls the definitions in `MaxMindDB`, which have the proofs. The metadata
decoder is the one in `MaxMindDB.Codec`, so it cannot read metadata that has
pointers.
-/

open MaxMindDB

def marker : List UInt8 :=
  [0xab, 0xcd, 0xef] ++ "MaxMind.com".toUTF8.toList

/-- The position of the last metadata marker in the file. -/
def findMarker (file : ByteArray) : Option Nat := Id.run do
  let size := marker.length
  if file.size < size then
    return none
  let mut pos := file.size - size
  repeat
    if (file.extract pos (pos + size)).toList == marker then
      return some pos
    if pos == 0 then
      return none
    pos := pos - 1
  return none

def findKey (key : String) : Pairs → Option Value
  | .nil => none
  | .cons k v rest => if k == key.toUTF8.toList then some v else findKey key rest

def metadataNat (pairs : Pairs) (key : String) : Except String Nat :=
  match findKey key pairs with
  | some (.uint _ n) => .ok n
  | some _ => .error s!"the metadata key {key} is not an unsigned integer"
  | none => .error s!"the metadata has no key {key}"

structure Database where
  layout : Layout
  ipVersion : Nat
  tree : ByteArray

def openDatabase (path : System.FilePath) : IO Database := do
  let file ← IO.FS.readBinFile path
  let some markerPos := findMarker file
    | throw (IO.userError s!"{path}: no metadata marker")
  let metadata := (file.extract (markerPos + marker.length) file.size).toList
  let some (.map pairs, _) := decode (2 * metadata.length + 8) metadata
    | throw (IO.userError s!"{path}: the model cannot decode the metadata")
  let values : Except String (Nat × Nat × Nat) := do
    pure (← metadataNat pairs "node_count", ← metadataNat pairs "record_size",
      ← metadataNat pairs "ip_version")
  let (nodeCount, recordSize, ipVersion) ← IO.ofExcept values
  unless nodeCount > 0 && [24, 28, 32].contains recordSize && [4, 6].contains ipVersion do
    throw (IO.userError s!"{path}: metadata values that the model does not support")
  let layout : Layout := { nodeCount, recordSize, dataLen := 0 }
  unless layout.dataStart ≤ markerPos do
    throw (IO.userError s!"{path}: the search tree and the separator do not fit")
  return {
    layout := { layout with dataLen := markerPos - layout.dataStart }
    ipVersion
    tree := file.extract 0 layout.treeSize
  }

def hexValue (s : String) : Option Nat :=
  if s.isEmpty || s.length > 4 then none
  else s.toList.foldlM (init := 0) fun acc c =>
    if c.isDigit then some (acc * 16 + (c.toNat - '0'.toNat))
    else if 'a' ≤ c ∧ c ≤ 'f' then some (acc * 16 + (c.toNat - 'a'.toNat + 10))
    else none

/-- The 4 bytes of an IPv4 address in dotted form. -/
def parseIPv4 (s : String) : Option (List Nat) := do
  let parts := s.splitOn "."
  guard (parts.length = 4)
  parts.mapM fun part => do
    let n ← part.toNat?
    guard (n < 256)
    pure n

/-- The 16 bytes of an IPv6 address. The dotted form for the last 4 bytes is
    not supported. -/
def parseIPv6 (s : String) : Option (List Nat) := do
  let groups (part : String) : Option (List Nat) :=
    if part.isEmpty then some [] else (part.splitOn ":").mapM hexValue
  let all ← match s.splitOn "::" with
    | [whole] => groups whole
    | [left, right] => do
      let l ← groups left
      let r ← groups right
      guard (l.length + r.length ≤ 7)
      pure (l ++ List.replicate (8 - l.length - r.length) 0 ++ r)
    | _ => none
  guard (all.length = 8)
  pure (all.flatMap fun g => [g / 256, g % 256])

/-- The bits of the bytes, the most significant bit first. -/
def bitsOf (bytes : List Nat) : List Bool :=
  bytes.flatMap fun b => (List.range 8).map fun i => (b / 2 ^ (7 - i)) % 2 == 1

/-- The model's result for one address. An IPv6 address in an IPv4 database is
    invalid, as the specification requires. -/
def lookupAddress (db : Database) (address : String) : Except String Result := do
  let readNode := readTree db.layout.recordSize db.tree
  let run (bits : List Bool) : Result :=
    lookup db.layout.nodeCount db.layout.dataLen readNode bits
  match parseIPv4 address, parseIPv6 address with
  | some bytes, _ =>
    pure (run (if db.ipVersion = 6 then ipv4InIPv6 (bitsOf bytes) else bitsOf bytes))
  | none, some bytes =>
    pure (if db.ipVersion = 6 then run (bitsOf bytes) else .invalid)
  | none, none => throw s!"the model cannot parse the address {address}"

/-- The result that a vector expects. -/
def expected (vector : Lean.Json) : Except String Result := do
  match ← vector.getObjValAs? String "result" with
  | "data" =>
    pure (.data (← vector.getObjValAs? Nat "depth") (← vector.getObjValAs? Nat "offset"))
  | "empty" => pure (.empty (← vector.getObjValAs? Nat "depth"))
  | "error" => pure .invalid
  | other => throw s!"unknown result {other}"

def check (vectorsPath : System.FilePath) : IO UInt32 := do
  let dir := vectorsPath.parent.getD "."
  let mut databases : List (String × Database) := []
  let mut count := 0
  let mut failures := 0
  for line in ← IO.FS.lines vectorsPath do
    if line.trimAscii.isEmpty then
      continue
    let vector ← IO.ofExcept (Lean.Json.parse line)
    let name ← IO.ofExcept (vector.getObjValAs? String "database")
    let address ← IO.ofExcept (vector.getObjValAs? String "address")
    let db ← match databases.lookup name with
      | some db => pure db
      | none => do
        let db ← openDatabase (dir / name)
        databases := (name, db) :: databases
        pure db
    let want ← IO.ofExcept (expected vector)
    let got ← IO.ofExcept (lookupAddress db address)
    count := count + 1
    if got != want then
      failures := failures + 1
      IO.println s!"{name} {address}: the model gives {repr got}, the vector has {repr want}"
  IO.println s!"{count} vectors, {failures} differences"
  return if failures == 0 && count > 0 then 0 else 1

def main (args : List String) : IO UInt32 := do
  match args with
  | ["check", vectors] => check vectors
  | _ =>
    IO.eprintln "usage: mmdb-model check <vectors.jsonl>"
    return 2
