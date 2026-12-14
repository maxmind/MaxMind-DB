# Format decisions and follow-up work

This is a working file. It records the decisions of 2026-12-14 about the gaps in
the specification, and it lists the work that follows from them. No issue exists
yet for the items in the second part. Remove this file when each item has an
issue or is done.

Some items below describe a reader that returns wrong data for a corrupt
database. This file is on a public branch. Think about that before it goes to
the main branch.

## Part 1: decisions

The specification now has each of these decisions. The section names are those
in `MaxMind-DB-spec.md`.

| #   | Question                                                                      | Decision                                                                                                                                | Section of the specification                        |
| --- | ----------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------- |
| 1   | Are `languages` and `description` required?                                   | No. A reader must open a database without them. Absent is the same as empty.                                                            | languages, description                              |
| 2   | Is a `build_epoch` of 0 valid?                                                | Yes.                                                                                                                                    | build_epoch                                         |
| 3   | Is a `node_count` of 0 valid?                                                 | No. An empty tree has one node. A reader should reject 0.                                                                               | node_count                                          |
| 4   | Record sizes other than 24, 28 and 32                                         | Reserved. A reader must reject them.                                                                                                    | Node Layout                                         |
| 5   | A repeated key in a map of the data section                                   | A writer must not write one. A reader that builds a map should reject it. A reader that returns the pairs in file order need not check. | Maps                                                |
| 6   | A string that is not valid UTF-8                                              | A writer must write valid UTF-8. A reader that makes a Unicode string should reject it and should not replace bytes.                    | UTF-8 string                                        |
| 7   | An unknown or deprecated type in a field that the reader skips                | The reader must reject it. It cannot know the length of the field.                                                                      | Data Field Format                                   |
| 8   | An IPv6 address in an IPv4 database                                           | The reader must report an error. It must not search with a part of the address.                                                         | IPv4 addresses in an IPv6 tree                      |
| 9   | The order of the bytes in a field header                                      | Control byte, then the extended type byte, then the size bytes.                                                                         | Payload Size                                        |
| 10  | An extended type byte of 0 or above 8, and the types 12 and 13                | Invalid. A reader must reject them.                                                                                                     | Data Field Format, data cache container, end marker |
| 11  | A boolean with a size above 1                                                 | Invalid. A reader must reject it.                                                                                                       | boolean                                             |
| 12  | A number that is longer than its type, or a float or double of a wrong length | Invalid. A reader must reject it. Leading zero bytes inside the limit are valid.                                                        | integer formats, double, float                      |
| 13  | The target of a pointer                                                       | It must be inside the section of the pointer and at the start of a field. A reader must reject a target outside the section.            | pointer                                             |
| 14  | The type of a map key                                                         | A UTF-8 string, or a pointer to one. A reader must reject each other type.                                                              | Maps                                                |
| 15  | A pointer cycle                                                               | Invalid. A reader need not detect the cycle itself. The resource limits stop the decoding.                                              | pointer                                             |
| 16  | The bytes of the separator                                                    | A writer must write 16 NULL bytes. A reader need not check them.                                                                        | Data Section Separator                              |
| 17  | A record that points into the separator or past the data section              | Invalid. A reader must reject the lookup.                                                                                               | Search Tree Validity                                |
| 18  | A search tree that is deeper than the address                                 | Invalid. A reader must reject the lookup.                                                                                               | Search Tree Validity                                |
| 19  | A record with the value 0, and cycles in the search tree                      | Invalid. This follows from decision 18. Shared subtrees are valid.                                                                      | Search Tree Validity                                |
| 20  | An IPv4 lookup in an IPv6 tree that ends before bit 96                        | Valid. The IPv4 prefix length is the depth minus 96, or 0 if the depth is 96 or less.                                                   | IPv4 addresses in an IPv6 tree                      |
| 21  | The data type of a metadata value                                             | A writer must use the type that the specification gives. A reader should check it.                                                      | Database Metadata                                   |
| 22  | The marker bytes inside the metadata                                          | A writer must not write them.                                                                                                           | Database Metadata                                   |
| 23  | Metadata above 128KiB, and a metadata root that is a pointer                  | Both invalid. A reader should reject the first and need not check the second.                                                           | Database Metadata                                   |
| 24  | The depth count in libmaxminddb is one lower than the guidance                | No change. The guidance does not define conformance.                                                                                    | Maximum Data Structure Depth                        |

Decisions for the later phases of the plan:

| #   | Question                               | Decision                                 |
| --- | -------------------------------------- | ---------------------------------------- |
| 25  | Where the Lean project lives           | In this repository, in its own directory |
| 26  | The second reader for the shared cases | maxminddb-golang v2                      |
| 27  | The format of the test vectors         | JSON lines, one query per line           |
| 28  | CBMC in CI for libmaxminddb            | A separate job                           |

## Part 2: work that has no issue yet

The reader facts come from the main branch of each project on 2026-12-14. Check
each item again before you open an issue. The Java reader was not read.

| Project                  | Commit              |
| ------------------------ | ------------------- |
| MaxMind-DB-Reader-python | `5dc85bb`           |
| MaxMind-DB-Reader-php    | `b248107`           |
| MaxMind-DB-Reader-ruby   | `d5dfa15`           |
| MaxMind-DB-Reader-dotnet | `0f76b7e`           |
| maxminddb-golang         | v2.10.0 (`7f5a8ca`) |
| mmdbwriter               | `a0b8a96`           |

Each item names the decision that it comes from. "Wrong data" marks an item in
which a reader can return data that is not in the data section, or that differs
from the data that other readers return.

### libmaxminddb

Done on the branch `wstorey/format-decisions` of libmaxminddb: decisions 1 and
2, and a fuzz target that calls more of the API.

- When a required metadata key is absent, `MMDB_open()` returns
  `MMDB_LOOKUP_PATH_DOES_NOT_MATCH_DATA_ERROR`. The manual says that
  `MMDB_INVALID_METADATA_ERROR` includes missing metadata keys.
- The manual does not say that the library does not check UTF-8 (decision 6),
  and that `database_type`, the language names and the descriptions stop at the
  first NUL byte.
- Add tests with the three new databases:
  `libmaxminddb-metadata-no-languages.mmdb`,
  `libmaxminddb-metadata-no-description.mmdb` and
  `libmaxminddb-zero-epoch.mmdb`. The tests on the branch make such databases in
  a temporary file.
- The test data submodule on the branch points at a commit of the branch
  `wstorey/format-decisions` of this repository. Point it at a commit of the
  main branch when that branch is merged.
- Run the fuzz target under libFuzzer. It was built and run only with gcc and a
  file driver.
- ENG-6000 has the two errors in the manual about lookups.

### MaxMind-DB-Reader-python

- Decision 1: it rejects a database without `languages` or `description`
  (`maxminddb/reader.py:484-524`).
- Decision 2: it rejects a `build_epoch` of 0 (`maxminddb/reader.py:551-553`).
- Decision 3: it accepts a `node_count` of 0 (`maxminddb/reader.py:535-536`).
- Decision 11: it accepts a boolean with a size above 1
  (`maxminddb/decoder.py:128`).
- Decision 12: it accepts an unsigned integer of up to 16 bytes for each
  unsigned type (`maxminddb/decoder.py:310-316`).
- Decision 6: for invalid UTF-8 in the data section it raises
  `UnicodeDecodeError`, not `InvalidDatabaseError` (`maxminddb/decoder.py:381`,
  `:260`).
- Decision 5 and the metadata rule: for a repeated key, the last value wins
  (`maxminddb/decoder.py:216`).
- Decision 21: it checks the Python type and the range of a metadata value, not
  the data type in the file. For example, it accepts a `node_count` of the type
  `uint16` (`maxminddb/reader.py:484-494`, `:506-524`).
- The C extension opens the database with libmaxminddb. Check it again for
  decisions 1 and 2 when libmaxminddb has them.

### MaxMind-DB-Reader-php

- Decision 13, wrong data: it checks a pointer target only against the end of
  the file, so a pointer into the metadata decodes
  (`src/MaxMind/Db/Reader/Decoder.php:304-315`).
- Decision 17, wrong data: it checks a record only against the end of the file,
  so a record into the separator or the metadata decodes
  (`src/MaxMind/Db/Reader.php:377`).
- Decision 14: it accepts a map key of the type bytes
  (`src/MaxMind/Db/Reader/Decoder.php:470-472`).
- Decision 11: it accepts a boolean with a size above 1
  (`src/MaxMind/Db/Reader/Decoder.php:378-381`).
- Decision 12: it accepts an unsigned integer of up to 16 bytes for each
  unsigned type (`src/MaxMind/Db/Reader/Decoder.php:253`, `:276-280`).
- Decision 5 and the metadata rule: for a repeated key, the last value wins
  (`src/MaxMind/Db/Reader/Decoder.php:474`).
- Decision 3: it accepts a `node_count` of 0
  (`src/MaxMind/Db/Reader/Metadata.php:124-134`).
- Decision 21: it checks the PHP type of a metadata value, not the data type in
  the file (`src/MaxMind/Db/Reader/Metadata.php:124-161`).

### MaxMind-DB-Reader-ruby

- Decision 17, wrong data: it checks a record only against the end of the file,
  so a record into the separator or the metadata decodes
  (`lib/maxmind/db.rb:279`).
- Decision 13, wrong data: it checks a pointer target only against the end of
  the file (`lib/maxmind/db/memory_reader.rb:38-48`,
  `lib/maxmind/db/file_reader.rb:68-88`).
- Decision 14: it accepts a map key of each type
  (`lib/maxmind/db/decoder.rb:323-324`).
- Decision 11: it accepts a boolean with a size above 1
  (`lib/maxmind/db/decoder.rb:228-230`).
- Decision 6: it does not check that a string is valid UTF-8. It gives the bytes
  as a string with the UTF-8 encoding (`lib/maxmind/db/decoder.rb:331-339`).
- Decision 4: for an IPv6 database, it rejects a bad record size at the IPv4
  start walk, when it opens the database. For an IPv4 database, it rejects it
  only at the first lookup (`lib/maxmind/db.rb:136`, `:273`).
- Decision 21 and decision 23: it does not check the type of a metadata value,
  and it does not check that the metadata root is a map
  (`lib/maxmind/db/metadata.rb:62-72`).
- Decision 5 and the metadata rule: for a repeated key, the last value wins
  (`lib/maxmind/db/decoder.rb:324`).
- Decision 3: it accepts a `node_count` of 0.

Done on the main branch: it rejects an extended type byte of 0 (decision 10).

### MaxMind-DB-Reader-dotnet

- Decision 8, wrong data: for an IPv6 address in an IPv4 database it searches
  with the first 32 bits and returns that record, with no error
  (`MaxMind.Db/Reader.cs:348-410`).
- Decision 13, wrong data: it checks a pointer target only against the end of
  the file (`MaxMind.Db/Decoder.cs:191-195`).
- Decision 17, wrong data: it checks a record only against the end of the file
  (`MaxMind.Db/Reader.cs:338-343`).
- Decision 6: it replaces invalid UTF-8 bytes with U+FFFD
  (`MaxMind.Db/MemoryMapBuffer.cs:346-348`). Two different keys can then be
  equal.
- Decision 12: it accepts a `uint16` or an `int32` of up to 4 bytes
  (`MaxMind.Db/Decoder.cs:900-908`).
- Decision 7: it does not check the type of a value that it skips
  (`MaxMind.Db/Decoder.cs:728-730`).
- Decision 23: it searches the whole file for the marker and has no 128KiB limit
  (`MaxMind.Db/Reader.cs:412-427`).
- Decision 4: it rejects a bad record size only at the IPv4 start walk or at the
  first lookup (`MaxMind.Db/Reader.cs:155-163`, `:463`).
- Decision 5 and the metadata rule: a repeated key gives an `ArgumentException`
  for a dictionary target, and the last value wins for a model class
  (`MaxMind.Db/Decoder.cs:489-512`, `:578-587`). A wrong metadata type gives a
  `DeserializationException`. Neither is an `InvalidDatabaseException`.
- Decision 3: it accepts a `node_count` of 0.

### maxminddb-golang v2

- Decision 7: it does not check the type of a value that it skips
  (`internal/decoder/data_decoder.go:705-745`).
- Decision 23: it searches the whole file for the marker and has no 128KiB limit
  (`reader.go:312`).
- Decision 1: `Verify()` rejects a database with an empty or absent
  `description` (`verifier.go:183-189`). The reader itself opens it.
- Decision 3: it accepts a `node_count` of 0 at open (`reader.go:377-396`).
  `Verify()` rejects it (`verifier.go:209`).
- Decision 5: for a repeated key in a map of the data section, the last value
  wins in the reflection decoder (`internal/decoder/reflection.go:1832`).
- Decision 21: it does not check the data type of a metadata value at open.
  `Verify()` checks it (`internal/decoder/verifier.go:45-110`).

Done in v2.10.0: it rejects a bad record size at open (decision 4), and it
rejects a repeated key in the metadata map and in the `description` map.

### mmdbwriter

- Decision 6: it does not check that a string is valid UTF-8.
- Decision 22: nothing stops metadata that contains the marker bytes, for
  example in `DatabaseType` or `Description` (`tree.go:1180-1210`).
- Decision 2: a caller cannot set a `build_epoch` of 0, because 0 selects the
  default (`tree.go:187-189`). This is not a conformance problem.

### This repository

Test databases that do not exist yet. Each one fixes a decision for all readers.

- Decision 3: a `node_count` of 0.
- Decision 4: a `record_size` of 20 and of 36.
- Decision 5: a map in the data section with a repeated key.
- Decision 6: a string value in the data section that is not valid UTF-8. A map
  key exists: `maxminddb-python/bad-unicode-in-map-key.mmdb`.
- Decision 12: a `uint16` of 3 bytes, a float of 3 bytes and a double of 4
  bytes. A `uint32` with leading zero bytes, which is valid.
- Decision 13: a pointer in the metadata with a target after the end of the
  file.
- Decision 20: an IPv6 tree with a record at `::/64` exists
  (`MaxMind-DB-no-ipv4-search-tree.mmdb`). No document states the expected
  prefix length for readers.
- Decision 21: a `node_count` with the type `uint16`.
- Decision 22: metadata with the marker bytes in a bytes value.
- Decision 23: metadata above 128KiB, and a metadata root that is a pointer to a
  map.

Other work:

- Read the Java reader for each decision.
- The Go module of this repository uses maxminddb-golang v2.9.1. The conformance
  cases also pass with v2.10.0. Update the module.

## Part 3: the state of the plan

The work is on the branches `wstorey/format-decisions` of this repository and of
libmaxminddb.

Phase 0 is done: the decisions are in the specification.

Phase 1 is done:

- The Lean model in `lean` covers the lookup, the node layout, and the data
  fields without pointers.
- The lookup cases in `conformance` have 102 vectors. The Lean model,
  maxminddb-golang and libmaxminddb each give the result of each vector.
- libmaxminddb has CBMC harnesses for the search tree code in `cbmc`.

Phase 2 is done:

- The Lean model has the data fields with pointers, the reader resource limits,
  the metadata rules, and a whole database. The program `mmdb-model` runs it.
- New theorems:
  - The reader gives the value of each field that the format has, with pointers,
    and it gives no other value.
  - The bytes that a writer stores have the value that it stored, and a reader
    gets it back, also through a pointer.
  - A reader that skips a field ends where the decoder ends.
  - A reader gets back each pointer value that a writer stored.
  - If the metadata does not contain the marker, the search of the reader finds
    the start of the metadata. If the metadata contains the marker, the reader
    does not find it.
- The decode cases in `conformance` have 67 vectors. The Lean model,
  maxminddb-golang and libmaxminddb each give the result of each vector.
- `cmd/model-diff` compares the model with a reader. With the adapter of
  libmaxminddb, the two agree on each fixture database, on 5,000 databases that
  mmdbwriter generated, and on 138,000 mutants. For each generated database, the
  model also decodes the value that the writer got.

The comparison found one new difference. It is in the list for libmaxminddb
below.

Phase 3 is done. The CBMC harnesses of libmaxminddb, in `cbmc`, now check:

- `decode_one()` against the "Data Field Format" section, for each section size
  up to 4 GiB, each content and each offset. It reads only bytes of the section.
- A lookup from the top node with each IPv4 address, and a lookup from each
  start state with up to 128 bits of an address, against the lookup algorithm.
  The tree has 2 nodes. The usual CI run uses 32 bits from each start state, and
  the weekly run uses 128.
- `find_ipv4_start_node()`, for each tree of 2 nodes.
- `decode_one()` with `skip_map_or_array()`: where a field with its entries
  ends. The section has 6 bytes and the depth limit is 2.

Each harness fails for a bug that was put into the library for the test: 6 bugs
for `decode_one()`, 2 for the start node, 1 for a lookup with the bits after bit
32, and 2 for the skip function. With 2 other bugs in the depth limit of the
skip function, its harness did not finish. `run.sh` reports that as a failure.

Work that the phases left:

- The two new workflows did not run yet: `lean.yml` here and `cbmc.yml` in
  libmaxminddb. Check them on the first push.
- The test data submodule of libmaxminddb points at a commit of this branch, so
  that `t/conformance_lookup_t.c` and `t/conformance_decode_t.c` run. Point it
  at a commit of the main branch when this branch is merged. If the merge does
  not keep the commits of this branch, GitHub can remove the commit, and the
  submodule then does not update.
- A maintainer must review the statements of the theorems. `lean/README.md`
  lists them in plain words. This is the third exit criterion of phase 1.
- Theorems that do not exist yet:
  - The rules for the metadata keys: required and optional keys, unique keys,
    and the data type of each value.
  - The limits bound the work of a reader. This is phase 4 of the plan.
  - A writer that stores values with pointers at each level. The theorems cover
    a value without pointers and one pointer to such a value. The theorem about
    the format covers pointers at each level.
- No CI job runs `cmd/model-diff`. It needs Lean, a C compiler and libmaxminddb.
  The build systems of libmaxminddb do not build `t/model_adapter.c`.
- No other reader runs the cases in its own tests, and no other reader has an
  adapter for `cmd/model-diff`. The adapters for maxminddb-golang are in the Go
  tests of this repository.
- The decode cases have no form for a reader that gives the caller no data
  types.
- The CBMC harnesses for the search tree use a tree of 2 or 3 nodes, and the
  skip harness uses a small section and a depth limit of 2. CBMC did not finish
  with larger sizes. A proof for each size needs loop invariants, for example
  with Frama-C.
- No CBMC harness covers `MMDB_open()`, the metadata, the lookup of a path in a
  value, or `MMDB_get_entry_data_list()`.
- No case has a valid data offset with the high 4 bits of a 28-bit record set,
  and no case has a pointer of four bytes. Such databases are large.

Differences of libmaxminddb that `cmd/model-diff` knows:

- It counts the depth of a value in another way than the text of the
  specification (decision 24).
- It gives the metadata strings as C strings, which end at a NUL byte.
- It decodes only the metadata keys that it knows. It skips each other metadata
  value and does not follow the pointers in it, as its manual says. It opens a
  database in which such a value does not decode, and
  `MMDB_get_metadata_as_entry_data_list()` then fails. Since `languages` and
  `description` are optional, a database with a bad `languages` value under a
  wrong key name is such a database. The specification does not require a reader
  to check a value that it does not read.

The next step is phase 4: the resource limits of a reader.
