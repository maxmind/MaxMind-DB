import MaxMindDB.Bytes

/-!
The metadata marker: "Database Metadata" of the specification.

"The last occurrence of this string in the file marks the end of the data
section and the beginning of the metadata." A writer must keep the marker out
of the metadata. The theorems here say that this rule is sufficient for a
reader to find the metadata, and that it is necessary.
-/
namespace MaxMindDB

/-- "\xab\xcd\xefMaxMind.com" -/
def metadataMarker : Bytes :=
  [0xab, 0xcd, 0xef, 0x4d, 0x61, 0x78, 0x4d, 0x69, 0x6e, 0x64, 0x2e, 0x63, 0x6f, 0x6d]

#guard metadataMarker == [0xab, 0xcd, 0xef] ++ "MaxMind.com".toUTF8.toList

/-- The largest size of the metadata, with the marker. -/
def maxMetadataSize : Nat := 128 * 1024

/-! ## The rule for a writer -/

/-- The marker does not start again inside the marker. Its first byte is in
    no other place of it. -/
theorem marker_not_inside_marker (metadata : Bytes) (k : Nat) (h1 : 1 ≤ k) (h14 : k < 14) :
    ¬ metadataMarker <+: (metadataMarker ++ metadata).drop k := by
  have hk : k = 1 ∨ k = 2 ∨ k = 3 ∨ k = 4 ∨ k = 5 ∨ k = 6 ∨ k = 7 ∨ k = 8 ∨ k = 9 ∨ k = 10 ∨
      k = 11 ∨ k = 12 ∨ k = 13 := by omega
  rcases hk with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
    simp [metadataMarker, List.cons_prefix_cons]

/-- If the metadata does not contain the marker, the marker before the
    metadata is the last marker in the file. -/
theorem marker_is_last (body metadata : Bytes) (h : ¬ metadataMarker <:+: metadata)
    (i : Nat) (hi : body.length < i) :
    ¬ metadataMarker <+: (body ++ (metadataMarker ++ metadata)).drop i := by
  obtain ⟨k, rfl⟩ : ∃ k, i = body.length + k := ⟨i - body.length, by omega⟩
  have hdrop : (body ++ (metadataMarker ++ metadata)).drop (body.length + k) =
      (metadataMarker ++ metadata).drop k := by
    simp [List.drop_append]
  rw [hdrop]
  by_cases hk : k < 14
  · exact marker_not_inside_marker metadata k (by omega) hk
  · intro hprefix
    have hlen : metadataMarker.length = 14 := rfl
    rw [List.drop_append, List.drop_eq_nil_of_le (by omega), List.nil_append, hlen] at hprefix
    apply h
    obtain ⟨t, ht⟩ := hprefix
    exact ⟨metadata.take (k - 14), t, by rw [List.append_assoc, ht, List.take_append_drop]⟩

/-- The marker is at the end of the body. -/
theorem marker_at_end_of_body (body metadata : Bytes) :
    metadataMarker <+: (body ++ (metadataMarker ++ metadata)).drop body.length := by
  simp

/-- If the metadata contains the marker, a later marker is in the file. A
    reader that takes the last marker does not find the start of the
    metadata. -/
theorem later_marker_of_infix (body metadata : Bytes) (h : metadataMarker <:+: metadata) :
    ∃ i, body.length < i ∧ metadataMarker <+: (body ++ (metadataMarker ++ metadata)).drop i := by
  obtain ⟨s, t, hst⟩ := h
  have hlen : metadataMarker.length = 14 := rfl
  refine ⟨(body ++ (metadataMarker ++ s)).length, by simp [hlen]; omega, ?_⟩
  have hsplit : body ++ (metadataMarker ++ (s ++ metadataMarker ++ t)) =
      (body ++ (metadataMarker ++ s)) ++ (metadataMarker ++ t) := by
    simp [List.append_assoc]
  rw [← hst, hsplit, List.drop_left]
  exact List.prefix_append _ _

/-! ## The search of a reader -/

/-- The bytes of a file as a list. -/
def fileBytes (file : ByteArray) : Bytes := file.data.toList

/-- The marker is at `pos` in the file. -/
def markerMatches (file : ByteArray) (pos : Nat) : Bool :=
  (file.extract pos (pos + 14)).data.toList == metadataMarker

/-- Looks for the marker at `start` and then at each lower position, down to
    `lowest`. -/
def findMarkerFrom (file : ByteArray) (lowest : Nat) : Nat → Option Nat
  | 0 => if markerMatches file 0 then some 0 else none
  | pos + 1 =>
    if markerMatches file (pos + 1) then some (pos + 1)
    else if pos + 1 ≤ lowest then none
    else findMarkerFrom file lowest pos

/-- The position of the last metadata marker, if it is in the last 128KiB of
    the file. -/
def findMarker (file : ByteArray) : Option Nat :=
  if file.size < 14 then none
  else findMarkerFrom file (file.size - min file.size maxMetadataSize) (file.size - 14)

theorem findMarkerFrom_some (file : ByteArray) (lowest start p : Nat)
    (h : findMarkerFrom file lowest start = some p) :
    markerMatches file p = true ∧ p ≤ start ∧
      ∀ q, p < q → q ≤ start → markerMatches file q = false := by
  induction start with
  | zero =>
    simp only [findMarkerFrom] at h
    split at h
    · next hmatch =>
      cases h
      exact ⟨hmatch, Nat.le_refl 0, fun q hq hq0 => by omega⟩
    · cases h
  | succ start ih =>
    simp only [findMarkerFrom] at h
    split at h
    · next hmatch =>
      cases h
      exact ⟨hmatch, Nat.le_refl _, fun q hq hqs => by omega⟩
    · next hmatch =>
      split at h
      · cases h
      · obtain ⟨h1, h2, h3⟩ := ih h
        refine ⟨h1, by omega, fun q hq hqs => ?_⟩
        by_cases hlast : q = start + 1
        · subst hlast
          simpa using hmatch
        · exact h3 q hq (by omega)

theorem findMarkerFrom_none (file : ByteArray) (lowest start : Nat)
    (h : findMarkerFrom file lowest start = none) :
    ∀ q, lowest ≤ q → q ≤ start → markerMatches file q = false := by
  induction start with
  | zero =>
    simp only [findMarkerFrom] at h
    split at h
    · cases h
    · next hmatch =>
      intro q _ hq
      have : q = 0 := by omega
      subst this
      simpa using hmatch
  | succ start ih =>
    simp only [findMarkerFrom] at h
    split at h
    · cases h
    · next hmatch =>
      intro q hlow hq
      by_cases hlast : q = start + 1
      · subst hlast
        simpa using hmatch
      · split at h
        · omega
        · exact ih h q hlow (by omega)

/-- `markerMatches` is the marker at a position of the list of bytes. -/
theorem markerMatches_iff (file : ByteArray) (pos : Nat) :
    markerMatches file pos = true ↔ metadataMarker <+: (fileBytes file).drop pos := by
  have hlen : metadataMarker.length = 14 := rfl
  have hextract : (file.extract pos (pos + 14)).data.toList =
      ((fileBytes file).drop pos).take 14 := by
    simp [fileBytes, ByteArray.data_extract, List.extract]
  simp only [markerMatches, hextract, beq_iff_eq]
  constructor
  · intro h
    exact ⟨((fileBytes file).drop pos).drop 14, by rw [← h, List.take_append_drop]⟩
  · rintro ⟨t, ht⟩
    rw [← ht, ← hlen]
    simp

/-- A reader finds the start of the metadata of each file whose metadata does
    not contain the marker and is not larger than 128KiB with the marker. -/
theorem findMarker_of_valid (file : ByteArray) (body metadata : Bytes)
    (hfile : fileBytes file = body ++ (metadataMarker ++ metadata))
    (hmarker : ¬ metadataMarker <:+: metadata)
    (hsize : 14 + metadata.length ≤ maxMetadataSize) :
    findMarker file = some body.length := by
  have hlen : metadataMarker.length = 14 := rfl
  have hfilesize : file.size = body.length + (14 + metadata.length) := by
    have : file.size = (fileBytes file).length := by
      rw [fileBytes, Array.length_toList]
      rfl
    rw [this, hfile]
    simp [hlen]
  have hbody : markerMatches file body.length = true := by
    rw [markerMatches_iff, hfile]
    exact marker_at_end_of_body body metadata
  have hlater : ∀ q, body.length < q → markerMatches file q = false := by
    intro q hq
    have h := marker_is_last body metadata hmarker q hq
    rw [← hfile, ← markerMatches_iff] at h
    simpa using h
  unfold maxMetadataSize at hsize
  unfold findMarker
  have hlarge : ¬ file.size < 14 := by omega
  simp only [hlarge, ↓reduceIte]
  cases hfind : findMarkerFrom file (file.size - min file.size maxMetadataSize) (file.size - 14) with
  | none =>
    have h := findMarkerFrom_none file _ _ hfind body.length
      (by unfold maxMetadataSize; omega) (by omega)
    rw [hbody] at h
    cases h
  | some p =>
    obtain ⟨hmatch, hp, hrest⟩ := findMarkerFrom_some file _ _ p hfind
    by_cases hlt : p < body.length
    · have h := hrest body.length hlt (by omega)
      rw [hbody] at h
      cases h
    · by_cases hgt : body.length < p
      · rw [hlater p hgt] at hmatch
        cases hmatch
      · congr 1
        omega

end MaxMindDB
