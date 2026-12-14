/-!
The search tree lookup: "Search Lookup Algorithm" and "Search Tree Validity"
of the specification.

The file has two descriptions of a lookup. `walk` is the algorithm of the
specification. `Reaches` says what a path in the tree is, with no algorithm.
The main theorems say that the two agree.
-/
namespace MaxMindDB

/-- A record value, and the number of address bits that the search has used. -/
abbrev State := Nat × Nat

/-- The records of the search tree. `r node false` is the left record of
    `node`, and `r node true` is the right record. -/
abbrev ReadNode := Nat → Bool → Nat

/-- The search algorithm. `n` is the node count. A record value below `n` is a
    node number. The search uses one address bit for each node that it reads.
    It stops at the first record that is not a node number, or when it has no
    more bits. -/
def walk (n : Nat) (r : ReadNode) (s : State) : List Bool → State
  | [] => s
  | b :: bs => if s.1 < n then walk n r (r s.1 b, s.2 + 1) bs else s

/-- A search that is at a record that is not a node number does not move. -/
theorem walk_terminal (n : Nat) (r : ReadNode) (s : State) (bits : List Bool)
    (h : n ≤ s.1) : walk n r s bits = s := by
  cases bits with
  | nil => rfl
  | cons b bs => simp [walk, Nat.not_lt.mpr h]

/-- A search can stop at each point and continue from the state that it
    reached. -/
theorem walk_append (n : Nat) (r : ReadNode) (s : State) (xs ys : List Bool) :
    walk n r s (xs ++ ys) = walk n r (walk n r s xs) ys := by
  induction xs generalizing s with
  | nil => rfl
  | cons b bs ih =>
    by_cases h : s.1 < n
    · simp [walk, h, ih]
    · cases ys <;> simp [walk, h]

/-- The search uses no more bits than the address has. This holds for each
    tree, also for a tree with a cycle. -/
theorem depth_bound (n : Nat) (r : ReadNode) (s : State) (bits : List Bool) :
    s.2 ≤ (walk n r s bits).2 ∧ (walk n r s bits).2 ≤ s.2 + bits.length := by
  induction bits generalizing s with
  | nil => simp [walk]
  | cons b bs ih =>
    simp only [walk, List.length_cons]
    split
    · have h := ih (r s.1 b, s.2 + 1)
      simp only at h
      omega
    · omega

/-! ## What a path in the tree is -/

/-- `Reaches n r node path v` says that `path` is a path in the tree that
    starts at `node`: each record on the path before the last one is a node
    number, and the last record has the value `v`. -/
inductive Reaches (n : Nat) (r : ReadNode) : Nat → List Bool → Nat → Prop where
  | last {node : Nat} (b : Bool) (h : node < n) : Reaches n r node [b] (r node b)
  | step {node : Nat} (b : Bool) {bs : List Bool} {v : Nat} (h : node < n)
      (hnext : r node b < n) (rest : Reaches n r (r node b) bs v) :
      Reaches n r node (b :: bs) v

/-- If a path ends at a record that is not a node number, the search of an
    address that starts with that path stops there. -/
theorem walk_of_reaches {n : Nat} {r : ReadNode} {node v : Nat} {p : List Bool}
    (h : Reaches n r node p v) (hv : n ≤ v) (rest : List Bool) (d : Nat) :
    walk n r (node, d) (p ++ rest) = (v, d + p.length) := by
  induction h generalizing d with
  | @last node b hnode =>
    simp [walk, hnode, walk_terminal n r (r node b, d + 1) rest hv]
  | step b hnode hnext _ ih =>
    simp only [List.cons_append, walk, hnode, ↓reduceIte, List.length_cons]
    rw [ih hv (d + 1)]
    congr 1
    omega

/-- If the search stops at a record that is not a node number, the bits that
    it used are a path to that record. -/
theorem reaches_of_walk {n : Nat} {r : ReadNode} {node d v k : Nat}
    {bits : List Bool} (hnode : node < n)
    (h : walk n r (node, d) bits = (v, k)) (hv : n ≤ v) :
    ∃ p rest, bits = p ++ rest ∧ Reaches n r node p v ∧ k = d + p.length := by
  induction bits generalizing node d with
  | nil =>
    simp only [walk, Prod.mk.injEq] at h
    omega
  | cons b bs ih =>
    simp only [walk, hnode, ↓reduceIte] at h
    by_cases hnext : r node b < n
    · obtain ⟨p, rest, hbits, hreach, hk⟩ := ih hnext h
      refine ⟨b :: p, rest, by simp [hbits], Reaches.step b hnode hnext hreach, ?_⟩
      simp only [List.length_cons]
      omega
    · rw [walk_terminal n r _ bs (Nat.le_of_not_lt hnext)] at h
      simp only [Prod.mk.injEq] at h
      refine ⟨[b], bs, rfl, ?_, by simp; omega⟩
      rw [← h.1]
      exact Reaches.last b hnode

/-! ## The result of a lookup -/

/-- The result of a lookup. `depth` is the number of records that the search
    read. It is the prefix length of the network in the tree. -/
inductive Result where
  /-- The record points to `offset` in the data section. -/
  | data (depth offset : Nat)
  /-- The record is equal to the node count: the tree has no data. -/
  | empty (depth : Nat)
  /-- The database is invalid on this path. A reader must report an error. -/
  | invalid
  deriving DecidableEq, Repr

/-- The meaning of the record where the search stopped. `n` is the node
    count, and `dataLen` is the size of the data section in bytes. -/
def finish (n dataLen : Nat) (s : State) : Result :=
  if s.1 = n then .empty s.2
  else if n + 16 ≤ s.1 ∧ s.1 < n + 16 + dataLen then .data s.2 (s.1 - n - 16)
  else .invalid

/-- A lookup starts at node 0 with no bits used. -/
def lookup (n dataLen : Nat) (r : ReadNode) (bits : List Bool) : Result :=
  finish n dataLen (walk n r (0, 0) bits)

/-- A lookup gives data at `offset` with depth `k` exactly when the first `k`
    bits of the address are a path to a record with the value
    `n + 16 + offset`, and `offset` is inside the data section. -/
theorem lookup_data_iff (n dataLen : Nat) (r : ReadNode) (bits : List Bool)
    (k offset : Nat) (hn : 0 < n) :
    lookup n dataLen r bits = .data k offset ↔
      ∃ p rest, bits = p ++ rest ∧ Reaches n r 0 p (n + 16 + offset) ∧
        offset < dataLen ∧ k = p.length := by
  constructor
  · intro h
    unfold lookup finish at h
    generalize hw : walk n r (0, 0) bits = s at h
    obtain ⟨v, d⟩ := s
    simp only at h
    split at h
    · simp at h
    · split at h
      · next hrange =>
        simp only [Result.data.injEq] at h
        obtain ⟨p, rest, hbits, hreach, hk⟩ := reaches_of_walk hn hw (by omega)
        refine ⟨p, rest, hbits, ?_, by omega, by omega⟩
        have : v = n + 16 + offset := by omega
        rw [← this]
        exact hreach
      · simp at h
  · rintro ⟨p, rest, hbits, hreach, hoff, hk⟩
    unfold lookup
    rw [hbits, walk_of_reaches hreach (by omega) rest 0]
    unfold finish
    simp only
    have h1 : ¬ (n + 16 + offset = n) := by omega
    have h2 : n + 16 ≤ n + 16 + offset ∧ n + 16 + offset < n + 16 + dataLen := by omega
    simp only [h1, h2, ↓reduceIte, and_self, Result.data.injEq]
    omega

/-- A lookup finds no data with depth `k` exactly when the first `k` bits of
    the address are a path to a record that is equal to the node count. -/
theorem lookup_empty_iff (n dataLen : Nat) (r : ReadNode) (bits : List Bool)
    (k : Nat) (hn : 0 < n) :
    lookup n dataLen r bits = .empty k ↔
      ∃ p rest, bits = p ++ rest ∧ Reaches n r 0 p n ∧ k = p.length := by
  constructor
  · intro h
    unfold lookup finish at h
    generalize hw : walk n r (0, 0) bits = s at h
    obtain ⟨v, d⟩ := s
    simp only at h
    split at h
    · next hv =>
      simp only [Result.empty.injEq] at h
      obtain ⟨p, rest, hbits, hreach, hk⟩ := reaches_of_walk hn hw (by omega)
      subst hv
      exact ⟨p, rest, hbits, hreach, by omega⟩
    · split at h <;> simp at h
  · rintro ⟨p, rest, hbits, hreach, hk⟩
    unfold lookup
    rw [hbits, walk_of_reaches hreach (Nat.le_refl n) rest 0]
    unfold finish
    simp only [↓reduceIte, Result.empty.injEq]
    omega

/-- If the address has no more bits and the record is still a node number, the
    lookup is invalid: the tree is deeper than the address. -/
theorem lookup_invalid_of_node (n dataLen : Nat) (r : ReadNode) (bits : List Bool)
    (h : (walk n r (0, 0) bits).1 < n) : lookup n dataLen r bits = .invalid := by
  unfold lookup finish
  have h1 : ¬ ((walk n r (0, 0) bits).1 = n) := by omega
  have h2 : ¬ (n + 16 ≤ (walk n r (0, 0) bits).1 ∧
      (walk n r (0, 0) bits).1 < n + 16 + dataLen) := by omega
  simp [h1, h2]

/-- A result with data depends only on the bits that the search used. Each
    address in the network gives the same result. -/
theorem lookup_data_prefix (n dataLen : Nat) (r : ReadNode) (bits other : List Bool)
    (k offset : Nat) (hn : 0 < n) (h : lookup n dataLen r bits = .data k offset) :
    lookup n dataLen r (bits.take k ++ other) = .data k offset := by
  obtain ⟨p, rest, hbits, hreach, hoff, hk⟩ :=
    (lookup_data_iff n dataLen r bits k offset hn).mp h
  have htake : bits.take k = p := by simp [hbits, hk]
  rw [htake]
  exact (lookup_data_iff n dataLen r (p ++ other) k offset hn).mpr
    ⟨p, other, rfl, hreach, hoff, hk⟩

/-- The same for a result with no data. -/
theorem lookup_empty_prefix (n dataLen : Nat) (r : ReadNode) (bits other : List Bool)
    (k : Nat) (hn : 0 < n) (h : lookup n dataLen r bits = .empty k) :
    lookup n dataLen r (bits.take k ++ other) = .empty k := by
  obtain ⟨p, rest, hbits, hreach, hk⟩ := (lookup_empty_iff n dataLen r bits k hn).mp h
  have htake : bits.take k = p := by simp [hbits, hk]
  rw [htake]
  exact (lookup_empty_iff n dataLen r (p ++ other) k hn).mpr ⟨p, other, rfl, hreach, hk⟩

/-! ## IPv4 addresses in an IPv6 tree -/

/-- An IPv4 address in an IPv6 tree has 96 zero bits before its 32 bits. -/
def ipv4InIPv6 (bits : List Bool) : List Bool := List.replicate 96 false ++ bits

/-- The state after the 96 zero bits. A reader can compute it one time when it
    opens the database. The search can stop before it uses all 96 bits. -/
def ipv4Start (n : Nat) (r : ReadNode) : State :=
  walk n r (0, 0) (List.replicate 96 false)

/-- A lookup that starts from the saved state gives the same result as a
    lookup of the full 128 bits from node 0. This includes the depth, and the
    case in which the saved state is not a node. -/
theorem lookup_ipv4_start (n dataLen : Nat) (r : ReadNode) (bits : List Bool) :
    finish n dataLen (walk n r (ipv4Start n r) bits) =
      lookup n dataLen r (ipv4InIPv6 bits) := by
  unfold lookup ipv4InIPv6 ipv4Start
  rw [walk_append]

/-! ## The layout of the file -/

/-- The sizes that locate the sections of a database. -/
structure Layout where
  nodeCount : Nat
  /-- The record size in bits: 24, 28 or 32. -/
  recordSize : Nat
  /-- The size of the data section in bytes. -/
  dataLen : Nat

namespace Layout

/-- A node has two records. -/
def nodeBytes (l : Layout) : Nat := l.recordSize * 2 / 8

/-- "Calculating the Search Tree Section Size" in the specification. -/
def treeSize (l : Layout) : Nat := l.nodeBytes * l.nodeCount

/-- The data section starts after the 16 bytes of the separator. -/
def dataStart (l : Layout) : Nat := l.treeSize + 16

/-- The data section ends where the metadata marker starts. -/
def markerPos (l : Layout) : Nat := l.dataStart + l.dataLen

/-- The bytes of a node are inside the search tree. -/
theorem node_in_tree (l : Layout) (node : Nat) (h : node < l.nodeCount) :
    l.nodeBytes * node + l.nodeBytes ≤ l.treeSize := by
  unfold treeSize
  calc l.nodeBytes * node + l.nodeBytes = l.nodeBytes * (node + 1) := by
        rw [Nat.mul_add, Nat.mul_one]
    _ ≤ l.nodeBytes * l.nodeCount := Nat.mul_le_mul_left _ h

/-- A lookup never gives an offset in the separator, in the marker or in the
    metadata. -/
theorem data_before_marker (l : Layout) (r : ReadNode) (bits : List Bool)
    (k offset : Nat) (h : lookup l.nodeCount l.dataLen r bits = .data k offset) :
    l.dataStart ≤ l.dataStart + offset ∧ l.dataStart + offset < l.markerPos := by
  unfold lookup finish at h
  unfold markerPos
  split at h
  · simp at h
  · split at h
    · simp only [Result.data.injEq] at h
      omega
    · simp at h

end Layout

/-! ## Examples from the specification -/

-- "Let's assume we have a 24-bit tree with 1,000 nodes." A record of 6,000
-- gives the offset 4,984 into the data section.
example : finish 1000 4985 (6000, 20) = .data 20 4984 := by decide
-- The first byte of the data section.
example : finish 1000 4985 (1016, 20) = .data 20 0 := by decide
-- The record values from 1,001 through 1,015 are not valid.
example : finish 1000 4985 (1001, 20) = .invalid := by decide
example : finish 1000 4985 (1015, 20) = .invalid := by decide
-- A record that is equal to the node count has no data.
example : finish 1000 4985 (1000, 20) = .empty 20 := by decide
-- A record must point inside the data section.
example : finish 1000 4984 (6000, 20) = .invalid := by decide

end MaxMindDB
