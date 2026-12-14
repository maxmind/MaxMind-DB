import MaxMindDB.Section

/-!
A reader that skips a field must end at the same offset as a reader that
decodes it. If the two differ, the reader reads the next field from a wrong
offset.
-/
namespace MaxMindDB

/-- If the decoder gives a value for a field, `skipAt` gives the offset where
    the decoder ended. This holds for each section and for each limit. The
    four parts are for a field, a field after its header, the values of an
    array, and the pairs of a map. -/
theorem skip_agrees (w : Window) (lim : Limits) (fuel : Nat) :
    (∀ depth offset budget v next budget',
      decodeAt w lim fuel depth offset budget = .ok (v, next, budget') →
      skipAt w fuel offset = some next) ∧
    (∀ depth ty size payload budget v next budget',
      decodeBody w lim fuel depth ty size payload budget = .ok (v, next, budget') →
      skipBody w fuel ty size payload = some next) ∧
    (∀ depth n offset budget vs next budget',
      decodeValuesAt w lim fuel depth n offset budget = .ok (vs, next, budget') →
      skipValues w fuel n offset = some next) ∧
    (∀ depth n offset budget ps next budget',
      decodePairsAt w lim fuel depth n offset budget = .ok (ps, next, budget') →
      skipPairs w fuel n offset = some next) := by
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
        simp [skipValues, h.2.1]
      | succ n => simp [decodeValuesAt] at h
    · intro depth n offset budget ps next budget' h
      cases n with
      | zero =>
        simp only [decodePairsAt, Except.ok.injEq, Prod.mk.injEq] at h
        simp [skipPairs, h.2.1]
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
        · simp only [skipAt]
          split at h
          · cases h
          · next ty size payload hheader =>
            rw [hheader]
            exact ihBody _ _ _ _ _ _ _ _ h
          · next target after hheader =>
            rw [hheader]
            split at h
            · cases h
            · cases h
            · split at h
              · cases h
              · split at h
                · cases h
                · simp only [Except.ok.injEq, Prod.mk.injEq] at h
                  simp [h.2.1]
    · intro depth ty size payload budget v next budget' h
      simp only [decodeBody] at h
      simp only [skipBody]
      by_cases h7 : ty = 7
      · subst h7
        simp only [true_or, ↓reduceIte] at h ⊢
        split at h
        · cases h
        · split at h
          · cases h
          · next ps last b hpairs =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h
            rw [ihPairs _ _ _ _ _ _ _ hpairs, h.2.1]
      · by_cases h11 : ty = 11
        · subst h11
          simp only [or_true, ↓reduceIte, h7] at h ⊢
          split at h
          · cases h
          · split at h
            · cases h
            · next vs last b hvalues =>
              simp only [Except.ok.injEq, Prod.mk.injEq] at h
              rw [ihValues _ _ _ _ _ _ _ hvalues, h.2.1]
        · simp only [h7, h11, or_self, ↓reduceIte] at h ⊢
          by_cases h14 : ty = 14
          · simp only [h14, ↓reduceIte] at h ⊢
            split at h
            · simp only [Except.ok.injEq, Prod.mk.injEq] at h
              simp [h.2.1]
            · split at h
              · simp only [Except.ok.injEq, Prod.mk.injEq] at h
                simp [h.2.1]
              · cases h
          · simp only [h14, ↓reduceIte] at h ⊢
            split at h
            · cases h
            · split at h
              · cases h
              · split at h
                · cases h
                · simp only [Except.ok.injEq, Prod.mk.injEq] at h
                  simp [h.2.1]
    · intro depth n offset budget vs next budget' h
      cases n with
      | zero =>
        simp only [decodeValuesAt, Except.ok.injEq, Prod.mk.injEq] at h
        simp [skipValues, h.2.1]
      | succ n =>
        simp only [decodeValuesAt] at h
        split at h
        · cases h
        · next v1 next1 b1 h1 =>
          split at h
          · cases h
          · next vs1 last b2 h2 =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h
            simp only [skipValues, ihAt _ _ _ _ _ _ h1, ihValues _ _ _ _ _ _ _ h2, h.2.1]
    · intro depth n offset budget ps next budget' h
      cases n with
      | zero =>
        simp only [decodePairsAt, Except.ok.injEq, Prod.mk.injEq] at h
        simp [skipPairs, h.2.1]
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
              simp only [skipPairs, ihAt _ _ _ _ _ _ h1, ihAt _ _ _ _ _ _ h2,
                ihPairs _ _ _ _ _ _ _ h3, h.2.1]
        · cases h

end MaxMindDB
