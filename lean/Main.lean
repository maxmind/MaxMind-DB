import Lean.Data.Json
import MaxMindDB

/-!
`mmdb-model` runs the model on files.

- `mmdb-model check <vectors.jsonl>` runs the model on conformance cases and
  reports each difference.
- `mmdb-model run [--libmaxminddb] <database>` reads commands from the standard
  input and prints what the model gives for each one. A program that does the
  same with a reader prints the same lines, so that the two outputs can be
  compared. `../conformance/README.md` describes the commands and the output.

The code in this file has no proofs. It reads the files, prints the results,
and calls the definitions in `MaxMindDB`.
-/

open MaxMindDB

/-! ## Text forms -/

def hexDigits : Array Char := "0123456789abcdef".toList.toArray

def hexByte (b : UInt8) : String :=
  String.ofList [hexDigits[b.toNat / 16]!, hexDigits[b.toNat % 16]!]

def hexBytes (bs : Bytes) : String := String.join (bs.map hexByte)

/-- `n` in hexadecimal with `width` digits. -/
def hexNat (n width : Nat) : String :=
  String.ofList ((List.range width).reverse.map fun i => hexDigits[n / 16 ^ i % 16]!)

def unhex (s : String) : Option Bytes :=
  let value (c : Char) : Option Nat :=
    if c.isDigit then some (c.toNat - '0'.toNat)
    else if 'a' ≤ c ∧ c ≤ 'f' then some (c.toNat - 'a'.toNat + 10)
    else none
  let rec go : List Char → Option Bytes
    | [] => some []
    | [_] => none
    | a :: b :: rest => do
      let high ← value a
      let low ← value b
      let tail ← go rest
      pure (UInt8.ofNat (high * 16 + low) :: tail)
  go s.toList

mutual
  /-- The canonical text of a value. It keeps the type of each value. -/
  def dumpValue : Value → String
    | .str s => "s:" ++ hexBytes s
    | .bytes b => "y:" ++ hexBytes b
    | .uint .u16 n => s!"u16:{n}"
    | .uint .u32 n => s!"u32:{n}"
    | .uint .u64 n => s!"u64:{n}"
    | .uint .u128 n => "u128:" ++ hexNat n 32
    | .int32 n => s!"i32:{n}"
    | .double bits => "d:" ++ hexNat bits 16
    | .float bits => "f:" ++ hexNat bits 8
    | .bool b => if b then "b:1" else "b:0"
    | .map ps => "m{" ++ ",".intercalate (dumpPairs ps) ++ "}"
    | .array vs => "a[" ++ ",".intercalate (dumpValues vs) ++ "]"
  def dumpValues : Values → List String
    | .nil => []
    | .cons v rest => dumpValue v :: dumpValues rest
  def dumpPairs : Pairs → List String
    | .nil => []
    | .cons k v rest => ("s:" ++ hexBytes k ++ "=" ++ dumpValue v) :: dumpPairs rest
end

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
    guard (part.all Char.isDigit)
    let n ← part.toNat?
    guard (n < 256)
    pure n

/-- The 16 bytes of an IPv6 address. The last 4 bytes can be in dotted form. -/
def parseIPv6 (s : String) : Option (List Nat) := do
  let groups (part : String) : Option (List Nat) :=
    if part.isEmpty then some []
    else do
      let pieces := part.splitOn ":"
      let values ← pieces.mapM fun piece =>
        if piece.contains '.' then do
          let bytes ← parseIPv4 piece
          pure [bytes[0]! * 256 + bytes[1]!, bytes[2]! * 256 + bytes[3]!]
        else do
          pure [← hexValue piece]
      pure values.flatten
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

def parseAddress (s : String) : Option (List Nat) :=
  (parseIPv4 s).orElse fun _ => parseIPv6 s

def openFile (path : System.FilePath) (limits : Limits := {}) :
    IO (Except OpenError Database) := do
  return Database.open (← IO.FS.readBinFile path) limits

/-! ## The conformance cases -/

/-- The result that a lookup vector expects. -/
def expectedResult (vector : Lean.Json) : Except String Result := do
  match ← vector.getObjValAs? String "result" with
  | "data" =>
    pure (.data (← vector.getObjValAs? Nat "depth") (← vector.getObjValAs? Nat "offset"))
  | "empty" => pure (.empty (← vector.getObjValAs? Nat "depth"))
  | "error" => pure .invalid
  | other => throw s!"unknown result {other}"

/-- The model's text for the data of a lookup: the canonical text of the value,
    or `error` if a reader must reject the data. -/
def decodedText (db : Database) (result : Result) : String :=
  match result with
  | .data _ offset =>
    match db.decode offset with
    | .ok v => dumpValue v
    | .error _ => "error"
  | _ => "error"

def check (vectorsPath : System.FilePath) : IO UInt32 := do
  let dir := vectorsPath.parent.getD "."
  let mut databases : List (String × Except OpenError Database) := []
  let mut count := 0
  let mut failures := 0
  for line in ← IO.FS.lines vectorsPath do
    if line.trimAscii.isEmpty then
      continue
    let vector ← IO.ofExcept (Lean.Json.parse line)
    let name ← IO.ofExcept (vector.getObjValAs? String "database")
    let address ← IO.ofExcept (vector.getObjValAs? String "address")
    let opened ← match databases.lookup name with
      | some db => pure db
      | none => do
        let db ← openFile (dir / name)
        databases := (name, db) :: databases
        pure db
    let some bytes := parseAddress address
      | throw (IO.userError s!"the model cannot parse the address {address}")
    count := count + 1
    -- A vector has either the result of the lookup, or the value of the data.
    match vector.getObjValAs? String "dump" with
    | .ok want =>
      let got := match opened with
        | .ok db => decodedText db (db.lookup bytes)
        | .error _ => "error"
      if got != want then
        failures := failures + 1
        IO.println s!"{name} {address}: the model gives {got}, the vector has {want}"
    | .error _ =>
      let want ← IO.ofExcept (expectedResult vector)
      let got := match opened with
        | .ok db => db.lookup bytes
        | .error _ => .invalid
      if got != want then
        failures := failures + 1
        IO.println s!"{name} {address}: the model gives {repr got}, the vector has {repr want}"
  IO.println s!"{count} vectors, {failures} differences"
  return if failures == 0 && count > 0 then 0 else 1

/-! ## The comparison with a reader

The path commands follow `MMDB_aget_value()` of libmaxminddb: the lookup of a
path decodes only the fields on the path. It skips the other fields, checks
their encoding, and does not follow the pointers in them. -/

abbrev PathResult := Except String

def classOf : DecodeError → String
  | .invalid => "data"
  | .limit => "limit"

/-- No limit applies when one scalar is read. -/
def scalarLimits : Limits := { maxPayload := 2 ^ 64, maxValues := 2 ^ 64 }

/-- Reads the scalar field whose header was read. Returns the value and the
    offset after it. -/
def readScalar (w : Window) (ty size payload : Nat) : PathResult (Value × Nat) :=
  match decodeBody w scalarLimits 1 0 ty size payload {} with
  | .ok (v, next, _) => pure (v, next)
  | .error e => throw (classOf e)

structure Field where
  ty : Nat
  size : Nat
  payload : Nat
  /-- The offset of the field. For a pointer, the offset of its target. -/
  offset : Nat
  /-- For a pointer, the offset after the pointer. -/
  afterPointer : Option Nat

/-- Reads the header at `offset` and follows one pointer. It checks a scalar,
    as libmaxminddb does when it reads one. -/
def followField (w : Window) (offset : Nat) : PathResult Field := do
  let field ← match readHeader w offset with
    | none => throw "data"
    | some (.field ty size payload) =>
      pure { ty, size, payload, offset, afterPointer := none : Field }
    | some (.pointer target next) =>
      match readHeader w target with
      | some (.field ty size payload) =>
        pure { ty, size, payload, offset := target, afterPointer := some next : Field }
      | _ => throw "data"
  unless field.ty = 7 ∨ field.ty = 11 do
    discard <| readScalar w field.ty field.size field.payload
  pure field

/-- The offset after the field at `offset`, with the checks that libmaxminddb
    does on a field that it skips. -/
partial def skipChecked (w : Window) (maxDepth offset depth : Nat) : PathResult Nat := do
  let header ← match readHeader w offset with
    | none => throw "data"
    | some h => pure h
  if depth ≥ maxDepth then
    throw "limit"
  match header with
  | .pointer _ next => pure next
  | .field ty size payload =>
    if ty = 7 then
      let mut cur := payload
      for _ in [0:size] do
        match readHeader w cur with
        | some (.pointer _ _) => pure ()
        | some (.field 2 _ _) => pure ()
        | _ => throw "data"
        cur ← skipChecked w maxDepth cur (maxDepth - 1)
        cur ← skipChecked w maxDepth cur (depth + 1)
      pure cur
    else if ty = 11 then
      let mut cur := payload
      for _ in [0:size] do
        cur ← skipChecked w maxDepth cur (depth + 1)
      pure cur
    else
      pure (← readScalar w ty size payload).2

/-- The field that a path selects in the data at `offset`. `none` means that
    the path does not match the data. -/
partial def lookupPath (w : Window) (maxDepth offset : Nat) (path : List Bytes) :
    PathResult (Option Field) := do
  let mut field ← followField w offset
  for element in path do
    if field.ty = 7 then
      let mut cur := field.payload
      let mut found : Option Field := none
      for _ in [0:field.size] do
        let key ← followField w cur
        unless key.ty = 2 do
          throw "data"
        let (keyValue, keyEnd) ← readScalar w key.ty key.size key.payload
        cur := key.afterPointer.getD keyEnd
        if let .str k := keyValue then
          if k == element then
            found := some (← followField w cur)
            break
        cur ← skipChecked w maxDepth cur 0
      match found with
      | some next => field := next
      | none => return none
    else if field.ty = 11 then
      let some text := String.fromUTF8? ⟨element.toArray⟩ | return none
      let some index := text.toInt? | return none
      let index := if index < 0 then index + field.size else index
      if index < 0 ∨ index ≥ field.size then
        return none
      let mut cur := field.payload
      for _ in [0:index.toNat] do
        cur ← skipChecked w maxDepth cur 0
      field ← followField w cur
    else
      return none
  return some field

/-- libmaxminddb gives the metadata strings as C strings. They stop at the
    first NUL byte. -/
def cutAtNul (cut : Bool) (bs : Bytes) : Bytes :=
  if cut then bs.takeWhile (· != 0) else bs

def metaLine (m : Metadata) (cut : Bool) : String :=
  let hex (bs : Bytes) := hexBytes (cutAtNul cut bs)
  let langs := ",".intercalate (m.languages.map hex)
  let desc := ",".intercalate (m.description.map fun (k, v) => hex k ++ "=" ++ hex v)
  s!"META nc={m.nodeCount} rs={m.recordSize} ipv={m.ipVersion} type={hex m.databaseType} " ++
    s!"langs={langs} major={m.majorVersion} minor={m.minorVersion} epoch={m.buildEpoch} " ++
    s!"desc={desc}"

def decodeText (db : Database) (offset : Nat) : String :=
  match db.decode offset with
  | .ok v => "ok " ++ dumpValue v
  | .error e => "err " ++ classOf e

/-- The output line for one command. -/
def runCommand (db : Database) (line : String) : Option String := do
  let kind :: address :: path := (line.splitOn " ").filter (· ≠ "") | none
  let head := " ".intercalate (kind :: address :: path)
  let some bytes := parseAddress address | some s!"{head} gaierr"
  if (db.addressBits bytes).isNone then
    return s!"{head} err v6in4"
  match db.lookup bytes with
  | .invalid => some s!"{head} err tree"
  | .empty depth => some s!"{head} notfound {depth}"
  | .data depth offset =>
    if kind = "L" then
      some s!"{head} found {depth} {offset} {decodeText db offset}"
    else
      let elements ← path.mapM unhex
      match lookupPath db.data db.limits.maxDepth offset elements with
      | .error e => some s!"{head} -> err {e}"
      | .ok none => some s!"{head} -> err nomatch"
      | .ok (some field) =>
        if field.ty = 7 ∨ field.ty = 11 then
          some s!"{head} -> {decodeText db field.offset}"
        else
          match readScalar db.data field.ty field.size field.payload with
          | .ok (v, _) => some s!"{head} -> ok {dumpValue v}"
          | .error e => some s!"{head} -> err {e}"

def run (path : System.FilePath) (libmaxminddb : Bool) : IO UInt32 := do
  let limits : Limits := { levelRule := libmaxminddb }
  let out ← IO.getStdout
  match ← openFile path limits with
  | .error (.invalid _) => out.putStrLn "OPEN err metadata"
  | .error (.unsupported _) => out.putStrLn "OPEN err format"
  | .ok db =>
    out.putStrLn "OPEN ok"
    out.putStrLn (metaLine db.metadata libmaxminddb)
    out.putStrLn ("METALIST ok " ++ dumpValue db.metadata.value)
    let stdin ← IO.getStdin
    repeat
      let line ← stdin.getLine
      if line.isEmpty then
        break
      if let some result := runCommand db (line.trimAscii.toString) then
        out.putStrLn result
  return 0

def main (args : List String) : IO UInt32 := do
  match args with
  | ["check", vectors] => check vectors
  | ["run", database] => run database false
  | ["run", "--libmaxminddb", database] => run database true
  | _ =>
    IO.eprintln "usage: mmdb-model check <vectors.jsonl>"
    IO.eprintln "       mmdb-model run [--libmaxminddb] <database>"
    return 2
