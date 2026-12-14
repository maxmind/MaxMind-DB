import MaxMindDB.Lookup
import MaxMindDB.Records
import MaxMindDB.Section

/-!
A whole database: "Database Metadata", the layout of the file, and the three
operations of a reader: open the database, look up an address, and decode the
data.

The definitions in this file have no theorems yet. They use the definitions of
the other files, which have theorems.
-/
namespace MaxMindDB

/-- "\xab\xcd\xefMaxMind.com" -/
def metadataMarker : Bytes :=
  [0xab, 0xcd, 0xef] ++ "MaxMind.com".toUTF8.toList

/-- The largest size of the metadata, with the marker. -/
def maxMetadataSize : Nat := 128 * 1024

/-- The window of the bytes of `file` from `start` to `stop`. -/
def fileWindow (file : ByteArray) (start stop : Nat) : Window := fun offset count =>
  let first := start + offset
  if stop ≤ first then [] else (file.extract first (min stop (first + count))).toList

/-- The position of the last metadata marker, if it is in the last 128KiB of
    the file. -/
def findMarker (file : ByteArray) : Option Nat := Id.run do
  let size := metadataMarker.length
  if file.size < size then
    return none
  let lowest := file.size - min file.size maxMetadataSize
  let mut pos := file.size - size
  repeat
    if (file.extract pos (pos + size)).toList == metadataMarker then
      return some pos
    if pos ≤ lowest then
      return none
    pos := pos - 1
  return none

/-- The known keys of the metadata. -/
structure Metadata where
  nodeCount : Nat
  recordSize : Nat
  ipVersion : Nat
  databaseType : Bytes
  /-- Empty if the database has no `languages` key. -/
  languages : List Bytes
  majorVersion : Nat
  minorVersion : Nat
  buildEpoch : Nat
  /-- Empty if the database has no `description` key. -/
  description : List (Bytes × Bytes)
  /-- The whole metadata map, with the keys that this version does not know. -/
  value : Value

def Pairs.toList : Pairs → List (Bytes × Value)
  | .nil => []
  | .cons k v rest => (k, v) :: rest.toList

def Values.toList : Values → List Value
  | .nil => []
  | .cons v rest => v :: rest.toList

/-- "Each key in the metadata map must be unique." -/
def uniqueKeys (pairs : List (Bytes × α)) : Bool :=
  (pairs.map (·.1)).eraseDups.length == pairs.length

/-- Why a reader does not open a database. -/
inductive OpenError where
  /-- The database is not valid. -/
  | invalid (reason : String)
  /-- The database has a format version or a record size that this version of
      the specification does not define. -/
  | unsupported (reason : String)
  deriving Repr

/-- Reads the known keys from the metadata map. Each key must have the data
    type that the specification gives for it. -/
def readMetadata (value : Value) : Except OpenError Metadata := do
  let .map pairs := value | throw (.invalid "the metadata is not a map")
  let pairs := pairs.toList
  unless uniqueKeys pairs do
    throw (.invalid "the metadata repeats a key")
  let find (key : String) : Option Value := pairs.lookup key.toUTF8.toList
  let required (key : String) : Except OpenError Value :=
    match find key with
    | some v => pure v
    | none => throw (.invalid s!"the metadata has no key {key}")
  let uint (key : String) (kind : UIntKind) : Except OpenError Nat := do
    match ← required key with
    | .uint k n => if k = kind then pure n else throw (.invalid s!"{key} has another type")
    | _ => throw (.invalid s!"{key} has another type")
  let majorVersion ← uint "binary_format_major_version" .u16
  unless majorVersion = 2 do
    throw (.unsupported "the major version is not 2")
  let minorVersion ← uint "binary_format_minor_version" .u16
  let nodeCount ← uint "node_count" .u32
  unless nodeCount ≥ 1 do
    throw (.invalid "node_count is 0")
  let recordSize ← uint "record_size" .u16
  unless recordSize = 24 ∨ recordSize = 28 ∨ recordSize = 32 do
    throw (.unsupported "the record size is not 24, 28 or 32")
  let ipVersion ← uint "ip_version" .u16
  unless ipVersion = 4 ∨ ipVersion = 6 do
    throw (.invalid "ip_version is not 4 or 6")
  let buildEpoch ← uint "build_epoch" .u64
  let databaseType ← match ← required "database_type" with
    | .str s => pure s
    | _ => throw (.invalid "database_type is not a string")
  let languages ← match find "languages" with
    | none => pure []
    | some (.array vs) =>
      vs.toList.mapM fun
        | .str s => pure s
        | _ => throw (OpenError.invalid "a language is not a string")
    | some _ => throw (.invalid "languages is not an array")
  let description ← match find "description" with
    | none => pure []
    | some (.map ps) => do
      let entries ← ps.toList.mapM fun
        | (k, .str s) => pure (k, s)
        | _ => throw (OpenError.invalid "a description is not a string")
      unless uniqueKeys entries do
        throw (.invalid "the description repeats a key")
      pure entries
    | some _ => throw (.invalid "description is not a map")
  pure {
    nodeCount, recordSize, ipVersion, databaseType, languages, majorVersion,
    minorVersion, buildEpoch, description, value
  }

/-- A database that a reader has opened. -/
structure Database where
  file : ByteArray
  metadata : Metadata
  layout : Layout
  limits : Limits

namespace Database

/-- The data section, from the end of the separator to the marker. -/
def data (db : Database) : Window :=
  fileWindow db.file db.layout.dataStart db.layout.markerPos

/-- The metadata section, from the end of the marker to the end of the file. -/
def metadataWindow (file : ByteArray) (markerPos : Nat) : Window :=
  fileWindow file (markerPos + metadataMarker.length) file.size

/-- Opens a database: finds the metadata, decodes it, and checks that the
    search tree and the separator end before the marker. -/
def «open» (file : ByteArray) (limits : Limits := {}) : Except OpenError Database := do
  let some markerPos := findMarker file
    | throw (.invalid "no metadata marker in the last 128KiB")
  let value ← match decodeField (metadataWindow file markerPos) limits 0 with
    | .ok v => pure v
    | .error _ => throw (.invalid "the metadata does not decode")
  let metadata ← readMetadata value
  let layout : Layout :=
    { nodeCount := metadata.nodeCount, recordSize := metadata.recordSize, dataLen := 0 }
  unless layout.dataStart ≤ markerPos do
    throw (.invalid "the search tree and the separator do not end before the marker")
  let dataLen := markerPos - layout.dataStart
  -- "the data section size for the database is limited to 4GB"
  unless dataLen < 2 ^ 32 do
    throw (.invalid "the data section is too large")
  pure { file, metadata, limits, layout := { layout with dataLen } }

/-- The bits of an address for the search tree of this database: 4 or 16
    bytes. `none` for an IPv6 address in an IPv4 tree. -/
def addressBits (db : Database) (address : List Nat) : Option (List Bool) :=
  let bits := address.flatMap fun b => (List.range 8).map fun i => (b / 2 ^ (7 - i)) % 2 == 1
  if address.length = 4 then
    some (if db.metadata.ipVersion = 6 then ipv4InIPv6 bits else bits)
  else if db.metadata.ipVersion = 6 then some bits
  else none

/-- Looks up an address that is given as 4 or 16 bytes. -/
def lookup (db : Database) (address : List Nat) : Result :=
  match db.addressBits address with
  | none => .invalid
  | some bits =>
    MaxMindDB.lookup db.layout.nodeCount db.layout.dataLen
      (readTree db.layout.recordSize db.file) bits

/-- Decodes the data at an offset that a lookup gave. -/
def decode (db : Database) (offset : Nat) : Except DecodeError Value :=
  decodeField db.data db.limits offset

end Database

end MaxMindDB
