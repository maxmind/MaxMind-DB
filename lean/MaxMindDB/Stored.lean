import MaxMindDB.Pointer
import MaxMindDB.Represents

/-!
The bytes that a writer stores for a value represent that value. With
`decodeAt_of_represents`, this gives: a reader gets back each value that a
writer stored.
-/
namespace MaxMindDB

/-- The window at the end of `pre` starts with the bytes after `pre`. -/
theorem listWindow_at (pre rest : Bytes) (count : Nat) :
    listWindow (pre ++ rest) pre.length count = rest.take count := by
  simp [listWindow]

theorem listWindow_after (pre field rest : Bytes) (count : Nat) :
    listWindow (pre ++ (field ++ rest)) (pre.length + field.length) count =
      rest.take count := by
  have h := listWindow_at (pre ++ field) rest count
  simpa [List.append_assoc] using h

theorem encodeSize_length (size : Nat) : (encodeSize size).2.length ≤ 3 := by
  unfold encodeSize
  split <;> (try split) <;> (try split) <;> simp [toBEFixed_length]

theorem encodeHeader_length (ty size : Nat) :
    1 ≤ (encodeHeader ty size).length ∧ (encodeHeader ty size).length ≤ 5 := by
  have h := encodeSize_length size
  unfold encodeHeader
  split <;> simp <;> omega

/-- The first byte of a header says that the field is not a pointer. -/
theorem encodeHeader_cons (ty size : Nat) (hty : 2 ≤ ty ∧ ty ≤ 15) :
    ∃ c tail, encodeHeader ty size = c :: tail ∧ c.toNat / 32 ≠ 1 := by
  have hs := encodeSize_lt size
  unfold encodeHeader
  split
  · refine ⟨_, _, rfl, ?_⟩
    simp
    omega
  · refine ⟨_, _, rfl, ?_⟩
    simp
    omega

/-- A reader reads the header that a writer stored. -/
theorem readHeader_encodeHeader (pre rest : Bytes) (ty size : Nat)
    (hty : 2 ≤ ty ∧ ty ≤ 15) (hsize : size ≤ maxSize) :
    readHeader (listWindow (pre ++ (encodeHeader ty size ++ rest))) pre.length =
      some (.field ty size (pre.length + (encodeHeader ty size).length)) := by
  obtain ⟨hlen1, hlen5⟩ := encodeHeader_length ty size
  obtain ⟨c, tail, hcons, hc⟩ := encodeHeader_cons ty size hty
  have hdecode := decodeHeader_encodeHeader ty size
    (rest.take (5 - (encodeHeader ty size).length)) (by omega) hsize
  have hwindow : (encodeHeader ty size ++ rest).take 5 =
      encodeHeader ty size ++ rest.take (5 - (encodeHeader ty size).length) := by
    rw [List.take_append, List.take_of_length_le hlen5]
  unfold readHeader
  rw [listWindow_at, hwindow]
  rw [hcons] at hdecode ⊢
  simp only [List.cons_append, List.length_cons] at hdecode ⊢
  simp only [hc, ↓reduceIte, hdecode, Option.some.injEq, Header.field.injEq, true_and,
    List.length_append]
  omega

/-- A scalar field: a header, and then the payload. -/
theorem represents_scalar (pre post payload : Bytes) (ty size : Nat) (v : Value)
    (hty : 2 ≤ ty ∧ ty ≤ 15) (h7 : ty ≠ 7) (h11 : ty ≠ 11) (h14 : ty ≠ 14)
    (hlen : payload.length = size) (hsize : size ≤ maxSize)
    (hvalue : decodeScalar ty size payload = some v) :
    Represents (listWindow (pre ++ (encodeHeader ty size ++ (payload ++ post)))) pre.length v
      (pre.length + (encodeHeader ty size).length + size) := by
  have hwindow : listWindow (pre ++ (encodeHeader ty size ++ (payload ++ post)))
      (pre.length + (encodeHeader ty size).length) size = payload := by
    rw [listWindow_after]
    subst hlen
    simp
  refine Represents.field (readHeader_encodeHeader pre _ ty size hty hsize) ?_
  exact RepresentsBody.scalar h7 h11 h14 (by rw [hwindow]; exact hlen) (by rw [hwindow]; exact hvalue)

theorem le_maxSize {n : Nat} (h : n ≤ 16) : n ≤ maxSize := by
  unfold maxSize
  omega

theorem decodeScalar_int32_nonneg (n : Int) (h0 : 0 ≤ n) (h : n < 2 ^ 31) :
    decodeScalar 8 (toBE n.toNat).length (toBE n.toNat) = some (.int32 n) := by
  have hb : n.toNat < 256 ^ 4 := by omega
  have hl := toBE_length 4 n.toNat hb
  simp [decodeScalar, fromBE_toBE, hl]
  omega

theorem decodeScalar_int32_neg (n : Int) (h0 : n < 0) (h : -2 ^ 31 ≤ n) :
    decodeScalar 8 4 (toBEFixed 4 (n + 2 ^ 32).toNat) = some (.int32 n) := by
  generalize hm : (n + 2 ^ 32).toNat = m
  have hb : m < 256 ^ 4 := by omega
  simp [decodeScalar, fromBE_toBEFixed _ _ hb]
  omega

mutual
  /-- The bytes that `encode` gives for a value represent that value, at each
      place in a section. `pre` is the bytes before the field and `post` is
      the bytes after it. -/
  theorem represents_encode : ∀ (v : Value) (pre post : Bytes), v.WF →
      Represents (listWindow (pre ++ (encode v ++ post))) pre.length v
        (pre.length + (encode v).length)
    | .str s, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have h := represents_scalar pre post s 2 s.length (.str s) (by decide) (by decide)
        (by decide) (by decide) rfl hwf (by simp [decodeScalar])
      simpa [encode, List.append_assoc, Nat.add_assoc] using h
    | .bytes b, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have h := represents_scalar pre post b 4 b.length (.bytes b) (by decide) (by decide)
        (by decide) (by decide) rfl hwf (by simp [decodeScalar])
      simpa [encode, List.append_assoc, Nat.add_assoc] using h
    | .uint k n, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have hl := toBE_length k.maxBytes n hwf
      have hk := maxBytes_le k
      have hs : (toBE n).length ≤ maxSize := by unfold maxSize; omega
      have h := represents_scalar pre post (toBE n) k.type (toBE n).length (.uint k n)
        (by cases k <;> decide) (by cases k <;> decide) (by cases k <;> decide)
        (by cases k <;> decide) rfl hs (decodeScalar_uint k n hwf)
      simpa [encode, List.append_assoc, Nat.add_assoc] using h
    | .int32 n, pre, post, hwf => by
      simp only [Value.WF] at hwf
      by_cases hn : 0 ≤ n
      · have hb : n.toNat < 256 ^ 4 := by omega
        have hl := toBE_length 4 n.toNat hb
        have hs : (toBE n.toNat).length ≤ maxSize := by unfold maxSize; omega
        have h := represents_scalar pre post (toBE n.toNat) 8 (toBE n.toNat).length (.int32 n)
          (by decide) (by decide) (by decide) (by decide) rfl hs
          (decodeScalar_int32_nonneg n hn hwf.2)
        simpa [encode, hn, List.append_assoc, Nat.add_assoc] using h
      · have he : encode (.int32 n) = encodeHeader 8 4 ++ toBEFixed 4 (n + 2 ^ 32).toNat := by
          rw [encode]
          simp only [hn, ↓reduceIte]
        have hvalue := decodeScalar_int32_neg n (by omega) hwf.1
        rw [he]
        generalize (n + 2 ^ 32).toNat = m at hvalue ⊢
        have h := represents_scalar pre post (toBEFixed 4 m) 8 4 (.int32 n) (by decide)
          (by decide) (by decide) (by decide) (toBEFixed_length 4 _) (le_maxSize (by decide))
          hvalue
        simpa [List.append_assoc, Nat.add_assoc, toBEFixed_length] using h
    | .double bits, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have h := represents_scalar pre post (toBEFixed 8 bits) 3 8 (.double bits) (by decide)
        (by decide) (by decide) (by decide) (toBEFixed_length 8 _) (le_maxSize (by decide))
        (by simp [decodeScalar, fromBE_toBEFixed _ _ hwf])
      simpa [encode, List.append_assoc, Nat.add_assoc, toBEFixed_length] using h
    | .float bits, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have h := represents_scalar pre post (toBEFixed 4 bits) 15 4 (.float bits) (by decide)
        (by decide) (by decide) (by decide) (toBEFixed_length 4 _) (le_maxSize (by decide))
        (by simp [decodeScalar, fromBE_toBEFixed _ _ hwf])
      simpa [encode, List.append_assoc, Nat.add_assoc, toBEFixed_length] using h
    | .bool false, pre, post, _ => by
      have h := Represents.field
        (readHeader_encodeHeader pre post 14 0 (by decide) (le_maxSize (by decide)))
        RepresentsBody.boolFalse
      simpa [encode] using h
    | .bool true, pre, post, _ => by
      have h := Represents.field
        (readHeader_encodeHeader pre post 14 1 (by decide) (le_maxSize (by decide)))
        RepresentsBody.boolTrue
      simpa [encode] using h
    | .map ps, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have hheader := readHeader_encodeHeader pre (encodePairs ps ++ post) 7 ps.length
        (by decide) hwf.1
      have hps := representsPairs_encode ps (pre ++ encodeHeader 7 ps.length) post hwf.2
      simp only [List.append_assoc, List.length_append] at hps
      have h := Represents.field hheader (RepresentsBody.map hps)
      simpa [encode, List.append_assoc, Nat.add_assoc] using h
    | .array vs, pre, post, hwf => by
      simp only [Value.WF] at hwf
      have hheader := readHeader_encodeHeader pre (encodeValues vs ++ post) 11 vs.length
        (by decide) hwf.1
      have hvs := representsValues_encode vs (pre ++ encodeHeader 11 vs.length) post hwf.2
      simp only [List.append_assoc, List.length_append] at hvs
      have h := Represents.field hheader (RepresentsBody.array hvs)
      simpa [encode, List.append_assoc, Nat.add_assoc] using h

  theorem representsValues_encode : ∀ (vs : Values) (pre post : Bytes), vs.WF →
      RepresentsValues (listWindow (pre ++ (encodeValues vs ++ post))) vs.length pre.length vs
        (pre.length + (encodeValues vs).length)
    | .nil, pre, post, _ => by
      simpa [encodeValues, Values.length] using
        (RepresentsValues.nil : RepresentsValues (listWindow (pre ++ post)) 0 pre.length .nil _)
    | .cons v vs, pre, post, hwf => by
      simp only [Values.WF] at hwf
      have hv := represents_encode v pre (encodeValues vs ++ post) hwf.1
      have hvs := representsValues_encode vs (pre ++ encode v) post hwf.2
      simp only [List.append_assoc, List.length_append] at hvs
      have h := RepresentsValues.cons hv hvs
      simpa [encodeValues, Values.length, List.append_assoc, Nat.add_assoc] using h

  theorem representsPairs_encode : ∀ (ps : Pairs) (pre post : Bytes), ps.WF →
      RepresentsPairs (listWindow (pre ++ (encodePairs ps ++ post))) ps.length pre.length ps
        (pre.length + (encodePairs ps).length)
    | .nil, pre, post, _ => by
      simpa [encodePairs, Pairs.length] using
        (RepresentsPairs.nil : RepresentsPairs (listWindow (pre ++ post)) 0 pre.length .nil _)
    | .cons k v ps, pre, post, hwf => by
      simp only [Pairs.WF] at hwf
      have hk := represents_scalar pre (encode v ++ (encodePairs ps ++ post)) k 2 k.length
        (.str k) (by decide) (by decide) (by decide) (by decide) rfl hwf.1
        (by simp [decodeScalar])
      have hv := represents_encode v (pre ++ (encodeHeader 2 k.length ++ k))
        (encodePairs ps ++ post) hwf.2.1
      have hps := representsPairs_encode ps
        (pre ++ (encodeHeader 2 k.length ++ (k ++ encode v))) post hwf.2.2
      simp only [List.append_assoc, List.length_append, Nat.add_assoc] at hk hv hps
      have h := RepresentsPairs.cons hk hv hps
      simpa [encodePairs, Pairs.length, List.append_assoc, Nat.add_assoc] using h
end

/-- A reader gets back each value that a writer stored without pointers, at
    each place in a section, if the limits are large enough. The reader ends
    at the end of the bytes of the value. -/
theorem decodeAt_encode (v : Value) (pre post : Bytes) (hwf : v.WF) :
    ∃ d f, ∀ (lim : Limits) (fuel depth : Nat) (budget : Budget),
      lim.levelRule = false → f ≤ fuel → depth + d ≤ lim.maxDepth →
      budget.values + (1 + v.inner) ≤ lim.maxValues →
      budget.payload + v.payloadSize ≤ lim.maxPayload →
      decodeAt (listWindow (pre ++ (encode v ++ post))) lim fuel depth pre.length budget =
        .ok (v, pre.length + (encode v).length,
          ⟨budget.values + (1 + v.inner), budget.payload + v.payloadSize⟩) :=
  decodeAt_of_represents (represents_encode v pre post hwf)

/-- The bytes of a value start with a header, not with a pointer. -/
theorem encode_header (v : Value) (hwf : v.WF) :
    ∃ ty size rest, encode v = encodeHeader ty size ++ rest ∧ 2 ≤ ty ∧ ty ≤ 15 ∧
      size ≤ maxSize := by
  cases v with
  | str s => exact ⟨2, s.length, s, by simp [encode], by decide, by decide, hwf⟩
  | bytes b => exact ⟨4, b.length, b, by simp [encode], by decide, by decide, hwf⟩
  | uint k n =>
    have hl := toBE_length k.maxBytes n hwf
    have hk := maxBytes_le k
    exact ⟨k.type, (toBE n).length, toBE n, by simp [encode], by cases k <;> decide,
      by cases k <;> decide, le_maxSize (by omega)⟩
  | int32 n =>
    simp only [Value.WF] at hwf
    by_cases hn : 0 ≤ n
    · have hl := toBE_length 4 n.toNat (by omega)
      exact ⟨8, (toBE n.toNat).length, toBE n.toNat, by simp [encode, hn], by decide, by decide,
        le_maxSize (by omega)⟩
    · exact ⟨8, 4, toBEFixed 4 (n + 2 ^ 32).toNat, by rw [encode]; simp only [hn, ↓reduceIte],
        by decide, by decide, le_maxSize (by decide)⟩
  | double bits =>
    exact ⟨3, 8, toBEFixed 8 bits, by simp [encode], by decide, by decide, le_maxSize (by decide)⟩
  | float bits =>
    exact ⟨15, 4, toBEFixed 4 bits, by simp [encode], by decide, by decide,
      le_maxSize (by decide)⟩
  | bool b =>
    exact ⟨14, if b then 1 else 0, [], by simp [encode], by decide, by decide,
      le_maxSize (by split <;> decide)⟩
  | map ps => exact ⟨7, ps.length, encodePairs ps, by simp [encode], by decide, by decide, hwf.1⟩
  | array vs =>
    exact ⟨11, vs.length, encodeValues vs, by simp [encode], by decide, by decide, hwf.1⟩

/-- A pointer to a stored value has that value. The value is stored after
    `pre`. The pointer is stored in a later place, after `middle`. The field of
    the pointer ends after the bytes of the pointer. -/
theorem represents_pointer_to_encode (v : Value) (pre middle post : Bytes) (hwf : v.WF)
    (hoffset : pre.length < 2 ^ 32) :
    Represents
      (listWindow (pre ++ (encode v ++ (middle ++ (encodePointer pre.length ++ post)))))
      (pre.length + (encode v).length + middle.length) v
      (pre.length + (encode v).length + middle.length + (encodePointer pre.length).length) := by
  have hvalue := represents_encode v pre (middle ++ (encodePointer pre.length ++ post)) hwf
  obtain ⟨ty, size, rest, hencode, hty2, hty15, hsize⟩ := encode_header v hwf
  have hheader := readHeader_encodeHeader pre
    (rest ++ (middle ++ (encodePointer pre.length ++ post))) ty size ⟨hty2, hty15⟩ hsize
  have hpointer := readHeader_encodePointer (pre ++ (encode v ++ middle)) post pre.length hoffset
  simp only [List.append_assoc, List.length_append, ← Nat.add_assoc] at hpointer
  rw [hencode] at hvalue hpointer ⊢
  simp only [List.append_assoc] at hvalue hpointer ⊢
  cases hvalue with
  | field header body =>
    rw [hheader] at header
    cases header
    exact Represents.pointer hpointer hheader body
  | pointer header _ _ =>
    rw [hheader] at header
    cases header

/-- A reader gets back a value through a pointer to it. -/
theorem decodeAt_pointer_to_encode (v : Value) (pre middle post : Bytes) (hwf : v.WF)
    (hoffset : pre.length < 2 ^ 32) :
    ∃ d f, ∀ (lim : Limits) (fuel depth : Nat) (budget : Budget),
      lim.levelRule = false → f ≤ fuel → depth + d ≤ lim.maxDepth →
      budget.values + (1 + v.inner) ≤ lim.maxValues →
      budget.payload + v.payloadSize ≤ lim.maxPayload →
      decodeAt
          (listWindow (pre ++ (encode v ++ (middle ++ (encodePointer pre.length ++ post)))))
          lim fuel depth (pre.length + (encode v).length + middle.length) budget =
        .ok (v, pre.length + (encode v).length + middle.length +
            (encodePointer pre.length).length,
          ⟨budget.values + (1 + v.inner), budget.payload + v.payloadSize⟩) :=
  decodeAt_of_represents (represents_pointer_to_encode v pre middle post hwf hoffset)

end MaxMindDB
