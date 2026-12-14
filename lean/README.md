# Lean model of the MaxMind DB format

This directory has a model of parts of the MaxMind DB format in
[Lean 4](https://lean-lang.org/). Lean is a programming language and a proof
checker. The model is a set of definitions that follow the specification, and
theorems about those definitions. Lean checks each proof.

`MaxMind-DB-spec.md` is the specification. This model is a checked companion to
it. If the two differ, one of them has an error.

## What the model covers

| File                      | Part of the specification                                   | Theorems |
| ------------------------- | ----------------------------------------------------------- | -------- |
| `MaxMindDB/Lookup.lean`   | Search Lookup Algorithm, Search Tree Validity, IPv4 in IPv6 | Yes      |
| `MaxMindDB/Records.lean`  | Node Layout                                                 | Yes      |
| `MaxMindDB/Codec.lean`    | Output Data Section and Data Field Format, without pointers | Yes      |
| `MaxMindDB/Section.lean`  | Data fields with pointers, and the reader resource limits   | No       |
| `MaxMindDB/Skip.lean`     | Where a field ends when a reader skips it                   | Yes      |
| `MaxMindDB/Pointer.lean`  | Pointers                                                    | Yes      |
| `MaxMindDB/Database.lean` | Database Metadata, the layout of the file, a whole database | No       |
| `MaxMindDB/Bytes.lean`    | Big-endian numbers                                          | Yes      |

`Section.lean` and `Database.lean` have definitions that run, and the comparison
with the readers tests them. No theorem says yet that the decoder with pointers
gives back each value that a writer stored, that the limits of `Section.lean`
bound the work, or that the metadata rules hold.

`Main.lean` is the program `mmdb-model`. It runs the model on the conformance
cases in `../conformance`, and it prints the results of the model for a
database, for the comparison with a reader. It has no proofs. It reads the files
and calls the definitions of the model. The part that selects a value with a
path follows what libmaxminddb does, not the specification, which has no rule
for it.

## What the theorems say

A reviewer must read the statement of each theorem. Lean checks the proof, so
the proof does not need a review.

| Theorem                                     | Statement                                                                                                                                                                                            |
| ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `lookup_data_iff`                           | A lookup gives data at an offset with depth `k` exactly when the first `k` bits of the address are a path in the tree to a record that points to that offset, and the offset is in the data section. |
| `lookup_empty_iff`                          | A lookup finds no data with depth `k` exactly when the first `k` bits of the address are a path to a record that is equal to the node count.                                                         |
| `lookup_invalid_of_node`                    | If the address has no more bits and the record is a node number, the lookup is invalid.                                                                                                              |
| `lookup_data_prefix`, `lookup_empty_prefix` | The result depends only on the bits that the search used. Each address in the network gives the same result.                                                                                         |
| `lookup_ipv4_start`                         | A reader can save the state after the 96 zero bits for IPv4 addresses. A lookup from that state gives the same result and depth as a lookup of all 128 bits, also if the search ended before bit 96. |
| `depth_bound`                               | A search reads no more records than the address has bits. This holds for each tree, also for a tree with a cycle.                                                                                    |
| `Layout.node_in_tree`                       | The bytes of each node that a search reads are inside the search tree.                                                                                                                               |
| `Layout.data_before_marker`                 | A lookup never gives an offset in the separator, in the metadata marker or in the metadata.                                                                                                          |
| `decodeNode_encodeNode`                     | For 24, 28 and 32 bit records, a reader gets back the two records that a writer stored in a node.                                                                                                    |
| `roundtrip`                                 | For each value without pointers, the decoder gives back the value that the encoder wrote, and it uses exactly the bytes of that value.                                                               |
| `encodeSize_injective`                      | Two different sizes never have the same encoding.                                                                                                                                                    |
| `skip_agrees`                               | If the decoder with pointers gives a value for a field, a reader that skips the field without following pointers ends at the same offset. This holds for each section and each limit.                |
| `readHeader_encodePointer`                  | For each offset below 2^32, a reader gets back the offset that a writer stored in a pointer.                                                                                                         |

`Reaches` in `Lookup.lean` says what a path in the tree is. It does not use the
search algorithm, so `lookup_data_iff` and `lookup_empty_iff` compare the
algorithm with an independent description.

A round trip does not show that the definitions agree with the specification. An
encoder and a decoder with the same wrong constant also round-trip. Each file
has examples from the text of the specification for that reason, and the
conformance cases have results that a person wrote.

## How to check it

Install [elan](https://github.com/leanprover/elan), the Lean version manager. It
reads the Lean version from `lean-toolchain`. Then run this in this directory:

```sh
./check.sh
```

The script does these checks:

1. No proof has a hole (`sorry`).
2. Each file builds.
3. Each main theorem depends only on the three standard axioms of Lean.
4. The model gives the result of each conformance case.

The model uses only the Lean standard library.

## Rules for a change

- Do not add a proof with a hole, an axiom, or `native_decide`.
- Put a reference to the section of the specification on each definition.
- Add an example from the text of the specification for each new rule.
- When you change the statement of a theorem, say in the pull request what the
  new statement means in plain words.
- Change the Lean version on purpose, in its own change.
