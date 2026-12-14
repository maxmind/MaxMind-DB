import MaxMindDB.Codec

/-!
Data fields with pointers: "Output Data Section", "Pointers" and "Reader
Resource Limits" of the specification.

A pointer needs random access. A section is given here as a `Window`: a
function that returns the bytes from an offset. The decoder uses the header
decoder and the scalar decoder of `MaxMindDB.Codec`.
-/
namespace MaxMindDB

/-- `w offset count` is the bytes of a section from `offset`. It has `count`
    bytes, or fewer if the section ends before that. -/
abbrev Window := Nat → Nat → Bytes

/-- The window of a section that is a list of bytes. -/
def listWindow (data : Bytes) : Window := fun offset count =>
  (data.drop offset).take count

/-- Why a reader does not return a value. -/
inductive DecodeError where
  /-- The data is not valid. A reader must reject it. -/
  | invalid
  /-- The data is more than the limits of the reader permit. -/
  | limit
  deriving DecidableEq, Repr

/-- The limits of "Reader Resource Limits". -/
structure Limits where
  maxDepth : Nat := 512
  maxValues : Nat := 65536
  /-- The limit on the bytes of string and bytes values. -/
  maxPayload : Nat := 2097152
  /-- How the depth is counted. `false` is the rule of the specification: the
      depth increases when the reader enters a map or an array, or follows a
      pointer, and it must not exceed `maxDepth`. `true` is the rule of
      libmaxminddb: each value has a level, a value in a map or an array is
      one level below it, a pointer to a map or an array adds a level, and
      each level must be less than `maxDepth`. -/
  levelRule : Bool := false

/-- The work that one decode operation has done. -/
structure Budget where
  values : Nat := 0
  payload : Nat := 0

/-- The start of a field. -/
inductive Header where
  /-- A pointer to `target`. The next field starts at `next`. -/
  | pointer (target next : Nat)
  /-- A field of type `ty`. Its payload, or its first entry, is at `payload`. -/
  | field (ty size payload : Nat)

/-- The value of a pointer: "Pointers" in the specification. `sizeBits` is the
    two size bits of the control byte, `low` is its last three bits, and `raw`
    is the number in the bytes after the control byte. -/
def pointerValue (sizeBits low raw : Nat) : Nat :=
  match sizeBits with
  | 0 => low * 256 + raw
  | 1 => low * 65536 + raw + 2048
  | 2 => low * 16777216 + raw + 526336
  | _ => raw

/-- Reads the control byte and the bytes that belong to it. -/
def readHeader (w : Window) (offset : Nat) : Option Header :=
  match w offset 5 with
  | [] => none
  | c :: rest =>
    if c.toNat / 32 = 1 then
      let sizeBits := c.toNat / 8 % 4
      match takeN (sizeBits + 1) rest with
      | none => none
      | some (raw, _) =>
        some (.pointer (pointerValue sizeBits (c.toNat % 8) (fromBE raw))
          (offset + sizeBits + 2))
    else
      match decodeHeader (c :: rest) with
      | none => none
      | some (ty, size, after) =>
        some (.field ty size (offset + (rest.length + 1 - after.length)))

/-- The depth for the target of a pointer, or `none` if it is more than the
    limit permits. `ty` is the type of the target. -/
def pointerDepth (lim : Limits) (depth ty : Nat) : Option Nat :=
  if lim.levelRule then
    if ty = 7 ∨ ty = 11 then
      if lim.maxDepth ≤ depth + 1 then none else some (depth + 1)
    else some depth
  else if lim.maxDepth < depth + 1 then none
  else some (depth + 1)

/-- Counts the bytes of a string or a bytes value. `none` if they are more
    than the limit permits. -/
def chargePayload (lim : Limits) (ty size : Nat) (budget : Budget) : Option Budget :=
  if ty = 2 ∨ ty = 4 then
    if lim.maxPayload < budget.payload + size then none
    else some { budget with payload := budget.payload + size }
  else some budget

/-- A value, the offset after its field, and the work done. -/
abbrev Decoded (α : Type) := Except DecodeError (α × Nat × Budget)

mutual
  /-- Decodes the field at `offset` and follows pointers. `fuel` makes the
      recursion end. A caller gives enough fuel for the limits. -/
  def decodeAt (w : Window) (lim : Limits) :
      Nat → Nat → Nat → Budget → Decoded Value
    | 0, _, _, _ => .error .limit
    | fuel + 1, depth, offset, budget =>
      if lim.levelRule ∧ lim.maxDepth ≤ depth then .error .limit
      else if lim.maxValues ≤ budget.values then .error .limit
      else
        let budget := { budget with values := budget.values + 1 }
        match readHeader w offset with
        | none => .error .invalid
        | some (.field ty size payload) =>
          decodeBody w lim fuel depth ty size payload budget
        | some (.pointer target next) =>
          match readHeader w target with
          | none => .error .invalid
          -- "It is illegal for a pointer to point to another pointer."
          | some (.pointer _ _) => .error .invalid
          | some (.field ty size payload) =>
            match pointerDepth lim depth ty with
            | none => .error .limit
            | some depth =>
              match decodeBody w lim fuel depth ty size payload budget with
              | .error e => .error e
              | .ok (v, _, budget) => .ok (v, next, budget)

  /-- Decodes a field whose header was read. -/
  def decodeBody (w : Window) (lim : Limits) :
      Nat → Nat → Nat → Nat → Nat → Budget → Decoded Value
    | 0, _, _, _, _, _ => .error .limit
    | fuel + 1, depth, ty, size, payload, budget =>
      if ty = 7 ∨ ty = 11 then
        if ¬ lim.levelRule ∧ lim.maxDepth < depth + 1 then .error .limit
        else if ty = 7 then
          match decodePairsAt w lim fuel (depth + 1) size payload budget with
          | .error e => .error e
          | .ok (ps, next, budget) => .ok (.map ps, next, budget)
        else
          match decodeValuesAt w lim fuel (depth + 1) size payload budget with
          | .error e => .error e
          | .ok (vs, next, budget) => .ok (.array vs, next, budget)
      else if ty = 14 then
        if size = 0 then .ok (.bool false, payload, budget)
        else if size = 1 then .ok (.bool true, payload, budget)
        else .error .invalid
      else
        let bytes := w payload size
        if bytes.length ≠ size then .error .invalid
        else
          match chargePayload lim ty size budget with
          | none => .error .limit
          | some budget =>
            match decodeScalar ty size bytes with
            | none => .error .invalid
            | some v => .ok (v, payload + size, budget)

  def decodeValuesAt (w : Window) (lim : Limits) :
      Nat → Nat → Nat → Nat → Budget → Decoded Values
    | _, _, 0, offset, budget => .ok (.nil, offset, budget)
    | 0, _, _ + 1, _, _ => .error .limit
    | fuel + 1, depth, n + 1, offset, budget =>
      match decodeAt w lim fuel depth offset budget with
      | .error e => .error e
      | .ok (v, next, budget) =>
        match decodeValuesAt w lim fuel depth n next budget with
        | .error e => .error e
        | .ok (vs, last, budget) => .ok (.cons v vs, last, budget)

  def decodePairsAt (w : Window) (lim : Limits) :
      Nat → Nat → Nat → Nat → Budget → Decoded Pairs
    | _, _, 0, offset, budget => .ok (.nil, offset, budget)
    | 0, _, _ + 1, _, _ => .error .limit
    | fuel + 1, depth, n + 1, offset, budget =>
      match decodeAt w lim fuel depth offset budget with
      | .error e => .error e
      -- A key is a string, or a pointer to a string.
      | .ok (.str key, next, budget) =>
        match decodeAt w lim fuel depth next budget with
        | .error e => .error e
        | .ok (v, next, budget) =>
          match decodePairsAt w lim fuel depth n next budget with
          | .error e => .error e
          | .ok (ps, last, budget) => .ok (.cons key v ps, last, budget)
      | .ok _ => .error .invalid
end

/-- Fuel that is sufficient for each decode inside the limits. -/
def Limits.fuel (lim : Limits) : Nat := 4 * (lim.maxValues + lim.maxDepth) + 16

/-- Decodes the value of the field at `offset`, as a reader does for the data
    of a lookup or for the metadata. -/
def decodeField (w : Window) (lim : Limits) (offset : Nat) :
    Except DecodeError Value :=
  match decodeAt w lim lim.fuel 0 offset {} with
  | .error e => .error e
  | .ok (v, _, _) => .ok v

/-! ## Skipping a field

A reader that looks for one key of a map must find where each other field
ends. It does not follow pointers for that. -/

mutual
  /-- The offset after the field at `offset`. -/
  def skipAt (w : Window) : Nat → Nat → Option Nat
    | 0, _ => none
    | fuel + 1, offset =>
      match readHeader w offset with
      | none => none
      | some (.pointer _ next) => some next
      | some (.field ty size payload) => skipBody w fuel ty size payload

  def skipBody (w : Window) : Nat → Nat → Nat → Nat → Option Nat
    | 0, _, _, _ => none
    | fuel + 1, ty, size, payload =>
      if ty = 7 then skipPairs w fuel size payload
      else if ty = 11 then skipValues w fuel size payload
      else if ty = 14 then some payload
      else some (payload + size)

  def skipValues (w : Window) : Nat → Nat → Nat → Option Nat
    | _, 0, offset => some offset
    | 0, _ + 1, _ => none
    | fuel + 1, n + 1, offset =>
      match skipAt w fuel offset with
      | none => none
      | some next => skipValues w fuel n next

  def skipPairs (w : Window) : Nat → Nat → Nat → Option Nat
    | _, 0, offset => some offset
    | 0, _ + 1, _ => none
    | fuel + 1, n + 1, offset =>
      match skipAt w fuel offset with
      | none => none
      | some next =>
        match skipAt w fuel next with
        | none => none
        | some next => skipPairs w fuel n next
end

end MaxMindDB
