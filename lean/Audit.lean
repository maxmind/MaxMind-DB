import MaxMindDB

/-!
Prints the axioms that the main theorems depend on. `check.sh` fails if a
theorem depends on an axiom other than the three standard axioms of Lean.
-/

#print axioms MaxMindDB.lookup_data_iff
#print axioms MaxMindDB.lookup_empty_iff
#print axioms MaxMindDB.lookup_invalid_of_node
#print axioms MaxMindDB.lookup_data_prefix
#print axioms MaxMindDB.lookup_empty_prefix
#print axioms MaxMindDB.lookup_ipv4_start
#print axioms MaxMindDB.depth_bound
#print axioms MaxMindDB.Layout.node_in_tree
#print axioms MaxMindDB.Layout.data_before_marker
#print axioms MaxMindDB.decodeNode_encodeNode
#print axioms MaxMindDB.encodeSize_injective
#print axioms MaxMindDB.decodeHeader_encodeHeader
#print axioms MaxMindDB.roundtrip
#print axioms MaxMindDB.skip_agrees
#print axioms MaxMindDB.readHeader_encodePointer
