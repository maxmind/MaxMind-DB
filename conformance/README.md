# Conformance cases

This directory has cases that each MaxMind DB reader can run. A case gives an
input and the result that the specification requires. The cases do not depend on
a reader or on a programming language.

- The directory `lookup` has the cases for the search tree lookup.
- The directory `decode` has the cases for the data section.

## Lookup cases

`lookup/vectors.jsonl` has one case in each line. A line is a JSON object with
string and integer values only:

```json
{"database":"ipv6-24.mmdb","address":"1.2.3.4","result":"data","depth":128,"offset":0}
{"database":"ipv6-24.mmdb","address":"9.9.9.9","result":"empty","depth":101}
{"database":"ipv4-24.mmdb","address":"2001:db8::1","result":"error"}
```

| Field      | Meaning                                                                                |
| ---------- | -------------------------------------------------------------------------------------- |
| `database` | The name of a database in `lookup`.                                                    |
| `address`  | The IP address to look up.                                                             |
| `result`   | `data`, `empty` or `error`.                                                            |
| `depth`    | The number of records that the search reads. Present for `data` and `empty`.           |
| `offset`   | The offset of the data in the data section, without the separator. Present for `data`. |

The results:

- `data`: the search ends at a record that points into the data section.
- `empty`: the search ends at a record that is equal to the node count. The
  database has no data for the address.
- `error`: the specification says that a reader must reject this lookup. A
  reader passes if it reports an error when it opens the database or when it
  does the lookup. It fails if it returns data or reports that it found no data.

### How to run the cases in a reader

A reader needs a small adapter. These rules apply:

- `depth` counts from the top node of the search tree. For an IPv4 address in an
  IPv6 database, it includes the 96 zero bits. A reader that reports an IPv4
  prefix length for such a lookup must add 96 before the comparison. The search
  can end before bit 96. The depth is then less than 96, and the IPv4 prefix
  length is 0.
- A reader that does not report a prefix length for an `empty` result can skip
  the comparison of `depth` for that result.
- A reader that does not report the offset can decode the data. Each database
  has the same data section:

  | Offset | Value        |
  | ------ | ------------ |
  | 0      | `"a"`        |
  | 2      | `"b"`        |
  | 4      | `"c"`        |
  | 6      | an empty map |

`pkg/writer/conformance_test.go` is an adapter for maxminddb-golang.

### The databases

The number at the end of a name is the record size.

| Database                      | What it has                                                                                                                                     |
| ----------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| `ipv4-{24,28,32}`             | A valid IPv4 tree. Results at depth 1, 2, 31 and 32. Records with the first and the last valid data offset.                                     |
| `ipv4-bad-records-{24,28,32}` | Records that point into the separator, and records that point after the data section.                                                           |
| `ipv4-deeper-than-address-24` | A tree that is deeper than an IPv4 address.                                                                                                     |
| `ipv4-record-zero-24`         | A record with the value 0, which points back to the top node.                                                                                   |
| `high-bits-28`                | 28-bit records with the high 4 bits set, in the left record of one node and in the right record of another node.                                |
| `ipv6-{24,28,32}`             | A valid IPv6 tree. The IPv4 addresses are below `::/96`. The networks `::ffff:0:0/96` and `2002::/16` share that subtree. Results at depth 128. |
| `ipv6-data-before-ipv4-24`    | A data record for `::/64`. The search for an IPv4 address ends before bit 96.                                                                   |
| `ipv6-empty-before-ipv4-24`   | The same, with a record for `::/64` that has no data.                                                                                           |
| `ipv6-deeper-than-address-24` | A tree that is deeper than an IPv6 address.                                                                                                     |

A database with a record that is not valid is not a valid database. The
specification defines the result only for the lookups that a reader must reject,
so these databases have only `error` cases.

### What the lookup cases do not cover

- The values of the high 4 bits of a 28-bit record. `high-bits-28` shows which
  record gets the bits, but a valid data offset with these bits set needs a data
  section of more than 16 MiB.
- Opening a database: the metadata and the layout of the file.

## Decode cases

`decode/vectors.jsonl` has one case in each line:

```json
{"database":"values-24.mmdb","address":"2.0.0.1","case":"the string abc","dump":"s:616263"}
{"database":"values-24.mmdb","address":"42.0.0.1","case":"a boolean with the size 2","dump":"error"}
```

| Field      | Meaning                                                                        |
| ---------- | ------------------------------------------------------------------------------ |
| `database` | The name of a database in `decode`.                                            |
| `address`  | The IP address to look up. The data for it is the field of the case.           |
| `case`     | What the case has, for a person.                                               |
| `dump`     | The canonical text of the value, or `error` if a reader must reject the field. |

For `error`, a reader passes if it reports an error when it opens the database,
when it does the lookup, or when it decodes the data. A reader that stops
because of a resource limit also passes.

### The canonical text of a value

The canonical text keeps the data type of each value, so a case can tell a
`uint16` from a `uint32`.

| Data type | Text                                                | Example              |
| --------- | --------------------------------------------------- | -------------------- |
| string    | `s:` and the bytes in hexadecimal                   | `s:616263`           |
| bytes     | `y:` and the bytes in hexadecimal                   | `y:00ff7f`           |
| double    | `d:` and the 64 bits as 16 hexadecimal digits       | `d:3ff8000000000000` |
| float     | `f:` and the 32 bits as 8 hexadecimal digits        | `f:3fc00000`         |
| uint16    | `u16:` and the decimal number                       | `u16:7`              |
| uint32    | `u32:` and the decimal number                       | `u32:7`              |
| int32     | `i32:` and the decimal number                       | `i32:-1`             |
| uint64    | `u64:` and the decimal number                       | `u64:0`              |
| uint128   | `u128:` and the number as 32 hexadecimal digits     | `u128:000…05`        |
| boolean   | `b:0` or `b:1`                                      | `b:1`                |
| map       | `m{`, the pairs with a comma between them, and `}`  | `m{s:61=u16:1}`      |
| array     | `a[`, the values with a comma between them, and `]` | `a[b:1,s:78]`        |

A pair of a map is the text of the key, `=`, and the text of the value. The
pairs are in the order of the file. A pointer does not show in the text: the
text has the value that the pointer leads to. Hexadecimal digits are lower case.

`pkg/writer/conformance_test.go` writes the canonical text with
maxminddb-golang. A reader that gives the caller no data types cannot write it.
The cases have no form for such a reader yet.

### The databases for the decode cases

- `values-24` has each data type, the limits of the size encodings, pointers,
  and the fields that a reader must reject.
- `long-strings-24` has the two strings at the limit between two and three size
  bytes: 65,820 and 65,821 bytes.

### What the decode cases do not cover

- A pointer of four bytes, which needs a target from offset 526,336.
- A repeated key in a map, and a string that is not valid UTF-8. The
  specification does not require the same result from each reader for these.
- The exact resource limits of a reader.

## Where the results come from

A person wrote the result of each case from the specification, in
`pkg/writer/conformance.go`. No reader computed them. That file also writes the
databases, record by record. To write the files again, run
`go run ./cmd/write-test-data`.

Three checks compare the cases with independent code:

- The Lean model of the specification, in `lean`.
- maxminddb-golang, in the Go tests of this repository.
- libmaxminddb, in its tests `t/conformance_lookup_t.c` and
  `t/conformance_decode_t.c`.

## Comparison of a reader with the model

The cases are a fixed list. `cmd/model-diff` compares a reader with the Lean
model on more input: the fixture databases, mutants of them, and databases that
mmdbwriter generates from random data. For a generated database it also checks
that the model decodes the value that the writer got.

The comparison needs an adapter program for the reader. libmaxminddb has one in
`t/model_adapter.c`. The adapter and `mmdb-model run` take a database as their
argument, read commands from the standard input, and print lines in the same
form:

```text
L <address>                  look up the address and decode the whole value
P <address> <hex key>...     look up the address, then select a part of the
                             value with a path of map keys and array indexes
```

```text
OPEN ok                                    or: OPEN err <class>
META nc=<node count> rs=<record size> ipv=<IP version> type=<hex> langs=<hex,...>
     major=<n> minor=<n> epoch=<n> desc=<hex>=<hex>,...   (one line)
METALIST ok <canonical text>               or: METALIST err <class>
L <address> found <depth> <offset> ok <canonical text>
L <address> found <depth> <offset> err <class>
L <address> notfound <depth>
L <address> err <class>
P <address> <hex key>... -> ok <canonical text>
P <address> <hex key>... -> err <class>
```

The classes are `tree`, `data`, `limit`, `nomatch`, `v6in4`, `metadata` and
`format`. The comparison ignores the class when both programs reject.

To run it with libmaxminddb:

```sh
go run ./cmd/model-diff -model lean/.lake/build/bin/mmdb-model \
  -reader /path/to/model_adapter -libmaxminddb \
  -generated 1000 -mutants 100 test-data/*.mmdb
```

The option `-libmaxminddb` makes the model use the two rules of libmaxminddb
that differ from the text of the specification: its count of the depth, and
metadata strings that end at a NUL byte. The comparison reports one more known
difference without a failure: libmaxminddb decodes only the metadata keys that
it knows, so it opens a database in which another metadata value does not
decode.
