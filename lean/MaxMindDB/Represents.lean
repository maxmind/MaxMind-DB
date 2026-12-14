import MaxMindDB.Section

/-!
What a field in a section means, with no algorithm, no fuel and no limits.

`Represents w offset v next` says that the bytes at `offset` are a field with
the value `v`, and that the field ends at `next`. A field can be a pointer to a
field in another place. This is the format. `decodeAt` in `Section.lean` is a
reader, with limits. The theorem in this file says that the reader gives the
value of each field that the format has, if the limits are large enough.
-/
namespace MaxMindDB

mutual
  /-- The field at an offset has a value and ends at an offset. -/
  inductive Represents (w : Window) : Nat → Value → Nat → Prop where
    /-- A field that is stored at the offset. -/
    | field {offset ty size payload : Nat} {v : Value} {next : Nat}
        (header : readHeader w offset = some (.field ty size payload))
        (body : RepresentsBody w ty size payload v next) :
        Represents w offset v next
    /-- A pointer to a field. The field of the pointer ends after the bytes
        of the pointer. The target must not be a pointer. -/
    | pointer {offset target after ty size payload : Nat} {v : Value} {next : Nat}
        (header : readHeader w offset = some (.pointer target after))
        (targetHeader : readHeader w target = some (.field ty size payload))
        (body : RepresentsBody w ty size payload v next) :
        Represents w offset v after

  /-- The part of a field after its header: type, size, and the offset of the
      payload or of the first entry. -/
  inductive RepresentsBody (w : Window) : Nat → Nat → Nat → Value → Nat → Prop where
    | map {size payload : Nat} {ps : Pairs} {next : Nat}
        (pairs : RepresentsPairs w size payload ps next) :
        RepresentsBody w 7 size payload (.map ps) next
    | array {size payload : Nat} {vs : Values} {next : Nat}
        (values : RepresentsValues w size payload vs next) :
        RepresentsBody w 11 size payload (.array vs) next
    /-- The size of a boolean is its value. It has no payload. -/
    | boolFalse {payload : Nat} : RepresentsBody w 14 0 payload (.bool false) payload
    | boolTrue {payload : Nat} : RepresentsBody w 14 1 payload (.bool true) payload
    /-- Each other type has a payload of `size` bytes. -/
    | scalar {ty size payload : Nat} {v : Value}
        (notMap : ty ≠ 7) (notArray : ty ≠ 11) (notBool : ty ≠ 14)
        (length : (w payload size).length = size)
        (value : decodeScalar ty size (w payload size) = some v) :
        RepresentsBody w ty size payload v (payload + size)

  /-- The given number of fields, one after the other. -/
  inductive RepresentsValues (w : Window) : Nat → Nat → Values → Nat → Prop where
    | nil {offset : Nat} : RepresentsValues w 0 offset .nil offset
    | cons {n offset middle next : Nat} {v : Value} {vs : Values}
        (head : Represents w offset v middle)
        (tail : RepresentsValues w n middle vs next) :
        RepresentsValues w (n + 1) offset (.cons v vs) next

  /-- The given number of pairs. Each key is a string, or a pointer to a
      string. -/
  inductive RepresentsPairs (w : Window) : Nat → Nat → Pairs → Nat → Prop where
    | nil {offset : Nat} : RepresentsPairs w 0 offset .nil offset
    | cons {n offset afterKey afterValue next : Nat} {key : Bytes} {v : Value} {ps : Pairs}
        (keyField : Represents w offset (.str key) afterKey)
        (valueField : Represents w afterKey v afterValue)
        (tail : RepresentsPairs w n afterValue ps next) :
        RepresentsPairs w (n + 1) offset (.cons key v ps) next
end

/-! ## The work to decode a value -/

mutual
  /-- The number of values inside a value that a reader counts. A key and a
      value of a map are one value each. -/
  def Value.inner : Value → Nat
    | .map ps => ps.counted
    | .array vs => vs.counted
    | _ => 0
  def Values.counted : Values → Nat
    | .nil => 0
    | .cons v vs => 1 + v.inner + vs.counted
  def Pairs.counted : Pairs → Nat
    | .nil => 0
    | .cons _ v ps => 2 + v.inner + ps.counted
end

mutual
  /-- The number of bytes in the strings and the bytes values of a value. -/
  def Value.payloadSize : Value → Nat
    | .str s => s.length
    | .bytes b => b.length
    | .map ps => ps.payloadSize
    | .array vs => vs.payloadSize
    | _ => 0
  def Values.payloadSize : Values → Nat
    | .nil => 0
    | .cons v vs => v.payloadSize + vs.payloadSize
  def Pairs.payloadSize : Pairs → Nat
    | .nil => 0
    | .cons key v ps => key.length + v.payloadSize + ps.payloadSize
end

/-- A scalar has no values inside it. A string or a bytes value has `size`
    bytes that a reader counts. -/
theorem decodeScalar_cost (ty size : Nat) (bytes : Bytes) (v : Value)
    (hlen : bytes.length = size) (h : decodeScalar ty size bytes = some v) :
    v.inner = 0 ∧ v.payloadSize = if ty = 2 ∨ ty = 4 then size else 0 := by
  unfold decodeScalar at h
  repeat' split at h
  all_goals cases h
  all_goals simp_all [Value.inner, Value.payloadSize]

/-! ## The reader gives the value of each field -/

mutual
  /-- If the field at `offset` has the value `v`, the reader gives `v` and the
      end of the field, for each limit that is large enough. `d` is the depth
      that the value needs and `f` is the fuel. The reader counts
      `1 + v.inner` values and `v.payloadSize` bytes. -/
  theorem decodeAt_of_represents {w : Window} {offset : Nat} {v : Value} {next : Nat} :
      Represents w offset v next →
      ∃ d f, ∀ (lim : Limits) (fuel depth : Nat) (budget : Budget),
        lim.levelRule = false → f ≤ fuel → depth + d ≤ lim.maxDepth →
        budget.values + (1 + v.inner) ≤ lim.maxValues →
        budget.payload + v.payloadSize ≤ lim.maxPayload →
        decodeAt w lim fuel depth offset budget =
          .ok (v, next, ⟨budget.values + (1 + v.inner), budget.payload + v.payloadSize⟩)
    | .field header body => by
      obtain ⟨d, f, ih⟩ := decodeBody_of_represents body
      refine ⟨d, f + 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      have hv : ¬ lim.maxValues ≤ budget.values := by omega
      have h := ih lim fuel depth ⟨budget.values + 1, budget.payload⟩ hrule (by omega) hdepth
        (by simp only; omega) hpayload
      simp only [decodeAt, hrule, Bool.false_eq_true, false_and, ↓reduceIte, hv, header, h,
        Nat.add_assoc]
    | .pointer header targetHeader body => by
      obtain ⟨d, f, ih⟩ := decodeBody_of_represents body
      refine ⟨d + 1, f + 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      have hv : ¬ lim.maxValues ≤ budget.values := by omega
      have hd : ¬ lim.maxDepth < depth + 1 := by omega
      have h := ih lim fuel (depth + 1) ⟨budget.values + 1, budget.payload⟩ hrule (by omega)
        (by omega) (by simp only; omega) hpayload
      simp only [decodeAt, hrule, Bool.false_eq_true, false_and, ↓reduceIte, hv, header,
        targetHeader, pointerDepth, hd, h, Nat.add_assoc]

  theorem decodeBody_of_represents {w : Window} {ty size payload : Nat} {v : Value}
      {next : Nat} :
      RepresentsBody w ty size payload v next →
      ∃ d f, ∀ (lim : Limits) (fuel depth : Nat) (budget : Budget),
        lim.levelRule = false → f ≤ fuel → depth + d ≤ lim.maxDepth →
        budget.values + v.inner ≤ lim.maxValues →
        budget.payload + v.payloadSize ≤ lim.maxPayload →
        decodeBody w lim fuel depth ty size payload budget =
          .ok (v, next, ⟨budget.values + v.inner, budget.payload + v.payloadSize⟩)
    | .map pairs => by
      obtain ⟨d, f, ih⟩ := decodePairsAt_of_represents pairs
      refine ⟨d + 1, f + 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      have hd : ¬ lim.maxDepth < depth + 1 := by omega
      have h := ih lim fuel (depth + 1) budget hrule (by omega) (by omega) hvalues hpayload
      simp only [decodeBody, true_or, ↓reduceIte, hrule, Bool.false_eq_true, not_false_eq_true,
        true_and, hd, h, Value.inner, Value.payloadSize]
    | .array values => by
      obtain ⟨d, f, ih⟩ := decodeValuesAt_of_represents values
      refine ⟨d + 1, f + 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      have hd : ¬ lim.maxDepth < depth + 1 := by omega
      have h := ih lim fuel (depth + 1) budget hrule (by omega) (by omega) hvalues hpayload
      simp only [decodeBody, or_true, ↓reduceIte, hrule, Bool.false_eq_true, not_false_eq_true,
        true_and, hd, h, Value.inner, Value.payloadSize, (by decide : ¬ (11 = 7))]
    | .boolFalse => by
      refine ⟨0, 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      simp [decodeBody, Value.inner, Value.payloadSize]
    | .boolTrue => by
      refine ⟨0, 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      simp [decodeBody, Value.inner, Value.payloadSize]
    | .scalar notMap notArray notBool length value => by
      refine ⟨0, 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      obtain ⟨hinner, hsize⟩ := decodeScalar_cost _ _ _ _ length value
      by_cases hcounted : ty = 2 ∨ ty = 4
      · simp only [hcounted, ↓reduceIte] at hsize
        have hp : ¬ lim.maxPayload < budget.payload + size := by omega
        simp [decodeBody, notMap, notArray, notBool, length, chargePayload, hcounted, hp,
          value, hinner, hsize]
      · simp only [hcounted, ↓reduceIte] at hsize
        simp [decodeBody, notMap, notArray, notBool, length, chargePayload, hcounted, value,
          hinner, hsize]

  theorem decodeValuesAt_of_represents {w : Window} {n offset : Nat} {vs : Values}
      {next : Nat} :
      RepresentsValues w n offset vs next →
      ∃ d f, ∀ (lim : Limits) (fuel depth : Nat) (budget : Budget),
        lim.levelRule = false → f ≤ fuel → depth + d ≤ lim.maxDepth →
        budget.values + vs.counted ≤ lim.maxValues →
        budget.payload + vs.payloadSize ≤ lim.maxPayload →
        decodeValuesAt w lim fuel depth n offset budget =
          .ok (vs, next, ⟨budget.values + vs.counted, budget.payload + vs.payloadSize⟩)
    | .nil => by
      refine ⟨0, 0, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      simp [decodeValuesAt, Values.counted, Values.payloadSize]
    | @RepresentsValues.cons _ _ _ _ _ v _ head tail => by
      obtain ⟨d1, f1, ih1⟩ := decodeAt_of_represents head
      obtain ⟨d2, f2, ih2⟩ := decodeValuesAt_of_represents tail
      refine ⟨max d1 d2, max f1 f2 + 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      simp only [Values.counted, Values.payloadSize] at hvalues hpayload ⊢
      have h1 := ih1 lim fuel depth budget hrule (by omega) (by omega) (by omega) (by omega)
      have h2 := ih2 lim fuel depth
        ⟨budget.values + (1 + v.inner), budget.payload + v.payloadSize⟩ hrule (by omega)
        (by omega) (by show _ + _ + _ ≤ _; omega) (by show _ + _ + _ ≤ _; omega)
      simp only [decodeValuesAt, h1, h2, Nat.add_assoc]

  theorem decodePairsAt_of_represents {w : Window} {n offset : Nat} {ps : Pairs}
      {next : Nat} :
      RepresentsPairs w n offset ps next →
      ∃ d f, ∀ (lim : Limits) (fuel depth : Nat) (budget : Budget),
        lim.levelRule = false → f ≤ fuel → depth + d ≤ lim.maxDepth →
        budget.values + ps.counted ≤ lim.maxValues →
        budget.payload + ps.payloadSize ≤ lim.maxPayload →
        decodePairsAt w lim fuel depth n offset budget =
          .ok (ps, next, ⟨budget.values + ps.counted, budget.payload + ps.payloadSize⟩)
    | .nil => by
      refine ⟨0, 0, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      simp [decodePairsAt, Pairs.counted, Pairs.payloadSize]
    | @RepresentsPairs.cons _ _ _ _ _ _ key v _ keyField valueField tail => by
      obtain ⟨d1, f1, ih1⟩ := decodeAt_of_represents keyField
      obtain ⟨d2, f2, ih2⟩ := decodeAt_of_represents valueField
      obtain ⟨d3, f3, ih3⟩ := decodePairsAt_of_represents tail
      refine ⟨max d1 (max d2 d3), max f1 (max f2 f3) + 1, ?_⟩
      intro lim fuel depth budget hrule hfuel hdepth hvalues hpayload
      obtain ⟨fuel, rfl⟩ : ∃ k, fuel = k + 1 := ⟨fuel - 1, by omega⟩
      simp only [Pairs.counted, Pairs.payloadSize] at hvalues hpayload ⊢
      simp only [Value.inner, Value.payloadSize] at ih1
      have h1 := ih1 lim fuel depth budget hrule (by omega) (by omega) (by omega) (by omega)
      have h2 := ih2 lim fuel depth ⟨budget.values + (1 + 0), budget.payload + key.length⟩
        hrule (by omega) (by omega) (by show _ + _ + _ ≤ _; omega)
        (by show _ + _ + _ ≤ _; omega)
      have h3 := ih3 lim fuel depth
        ⟨budget.values + (1 + 0) + (1 + v.inner), budget.payload + key.length + v.payloadSize⟩
        hrule (by omega) (by omega) (by show _ + _ + _ + _ ≤ _; omega)
        (by show _ + _ + _ + _ ≤ _; omega)
      simp only [decodePairsAt, h1, h2, h3]
      simp only [Except.ok.injEq, Prod.mk.injEq, Budget.mk.injEq, true_and]
      omega
end

/-! ## The reader gives only values that the format has -/

/-- If the reader gives a value for a field, the field has that value and ends
    where the reader ended. The limits and the fuel can make the reader stop.
    They never change a value. This holds for each section, each limit and
    each rule for the depth. -/
theorem represents_of_decode (w : Window) (lim : Limits) (fuel : Nat) :
    (∀ depth offset budget v next budget',
      decodeAt w lim fuel depth offset budget = .ok (v, next, budget') →
      Represents w offset v next) ∧
    (∀ depth ty size payload budget v next budget',
      decodeBody w lim fuel depth ty size payload budget = .ok (v, next, budget') →
      RepresentsBody w ty size payload v next) ∧
    (∀ depth n offset budget vs next budget',
      decodeValuesAt w lim fuel depth n offset budget = .ok (vs, next, budget') →
      RepresentsValues w n offset vs next) ∧
    (∀ depth n offset budget ps next budget',
      decodePairsAt w lim fuel depth n offset budget = .ok (ps, next, budget') →
      RepresentsPairs w n offset ps next) := by
  induction fuel with
  | zero =>
    refine ⟨?_, ?_, ?_, ?_⟩
    · intro depth offset budget v next budget' h
      simp [decodeAt] at h
    · intro depth ty size payload budget v next budget' h
      simp [decodeBody] at h
    · intro depth n offset budget vs next budget' h
      cases n with
      | zero =>
        simp only [decodeValuesAt, Except.ok.injEq, Prod.mk.injEq] at h
        obtain ⟨rfl, rfl, _⟩ := h
        exact RepresentsValues.nil
      | succ n => simp [decodeValuesAt] at h
    · intro depth n offset budget ps next budget' h
      cases n with
      | zero =>
        simp only [decodePairsAt, Except.ok.injEq, Prod.mk.injEq] at h
        obtain ⟨rfl, rfl, _⟩ := h
        exact RepresentsPairs.nil
      | succ n => simp [decodePairsAt] at h
  | succ fuel ih =>
    obtain ⟨ihAt, ihBody, ihValues, ihPairs⟩ := ih
    refine ⟨?_, ?_, ?_, ?_⟩
    · intro depth offset budget v next budget' h
      simp only [decodeAt] at h
      split at h
      · cases h
      · split at h
        · cases h
        · split at h
          · cases h
          · next ty size payload hheader =>
            exact Represents.field hheader (ihBody _ _ _ _ _ _ _ _ h)
          · next target after hheader =>
            split at h
            · cases h
            · cases h
            · next ty size payload htarget =>
              split at h
              · cases h
              · split at h
                · cases h
                · next v' next' b hbody =>
                  simp only [Except.ok.injEq, Prod.mk.injEq] at h
                  obtain ⟨rfl, rfl, _⟩ := h
                  exact Represents.pointer hheader htarget (ihBody _ _ _ _ _ _ _ _ hbody)
    · intro depth ty size payload budget v next budget' h
      simp only [decodeBody] at h
      by_cases h7 : ty = 7
      · subst h7
        simp only [true_or, ↓reduceIte] at h
        split at h
        · cases h
        · split at h
          · cases h
          · next ps last b hpairs =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h
            obtain ⟨rfl, rfl, _⟩ := h
            exact RepresentsBody.map (ihPairs _ _ _ _ _ _ _ hpairs)
      · by_cases h11 : ty = 11
        · subst h11
          simp only [or_true, ↓reduceIte, h7] at h
          split at h
          · cases h
          · split at h
            · cases h
            · next vs last b hvalues =>
              simp only [Except.ok.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl, _⟩ := h
              exact RepresentsBody.array (ihValues _ _ _ _ _ _ _ hvalues)
        · simp only [h7, h11, or_self, ↓reduceIte] at h
          by_cases h14 : ty = 14
          · subst h14
            simp only [↓reduceIte] at h
            split at h
            · next hsize =>
              simp only [Except.ok.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl, _⟩ := h
              subst hsize
              exact RepresentsBody.boolFalse
            · split at h
              · next hsize =>
                simp only [Except.ok.injEq, Prod.mk.injEq] at h
                obtain ⟨rfl, rfl, _⟩ := h
                subst hsize
                exact RepresentsBody.boolTrue
              · cases h
          · simp only [h14, ↓reduceIte] at h
            split at h
            · cases h
            · next hlength =>
              split at h
              · cases h
              · split at h
                · cases h
                · next v' hvalue =>
                  simp only [Except.ok.injEq, Prod.mk.injEq] at h
                  obtain ⟨rfl, rfl, _⟩ := h
                  exact RepresentsBody.scalar h7 h11 h14 (by simpa using hlength) hvalue
    · intro depth n offset budget vs next budget' h
      cases n with
      | zero =>
        simp only [decodeValuesAt, Except.ok.injEq, Prod.mk.injEq] at h
        obtain ⟨rfl, rfl, _⟩ := h
        exact RepresentsValues.nil
      | succ n =>
        simp only [decodeValuesAt] at h
        split at h
        · cases h
        · next v1 next1 b1 h1 =>
          split at h
          · cases h
          · next vs1 last b2 h2 =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h
            obtain ⟨rfl, rfl, _⟩ := h
            exact RepresentsValues.cons (ihAt _ _ _ _ _ _ h1) (ihValues _ _ _ _ _ _ _ h2)
    · intro depth n offset budget ps next budget' h
      cases n with
      | zero =>
        simp only [decodePairsAt, Except.ok.injEq, Prod.mk.injEq] at h
        obtain ⟨rfl, rfl, _⟩ := h
        exact RepresentsPairs.nil
      | succ n =>
        simp only [decodePairsAt] at h
        split at h
        · cases h
        · next key next1 b1 h1 =>
          split at h
          · cases h
          · next v2 next2 b2 h2 =>
            split at h
            · cases h
            · next ps1 last b3 h3 =>
              simp only [Except.ok.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl, _⟩ := h
              exact RepresentsPairs.cons (ihAt _ _ _ _ _ _ h1) (ihAt _ _ _ _ _ _ h2)
                (ihPairs _ _ _ _ _ _ _ h3)
        · cases h

end MaxMindDB
