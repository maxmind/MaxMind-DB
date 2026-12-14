# Conformance cases

This directory has cases that each MaxMind DB reader can run. A case gives an
input and the result that the specification requires. The cases do not depend on
a reader or on a programming language.

The directory `lookup` has the cases for the search tree lookup.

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

### What the cases do not cover

- The values of the high 4 bits of a 28-bit record. `high-bits-28` shows which
  record gets the bits, but a valid data offset with these bits set needs a data
  section of more than 16 MiB.
- Opening a database: the metadata and the layout of the file.
- Decoding the data.

## Where the results come from

A person wrote the result of each case from the specification, in
`pkg/writer/conformance.go`. No reader computed them. That file also writes the
databases, record by record. To write the files again, run
`go run ./cmd/write-test-data`.

Three checks compare the cases with independent code:

- The Lean model of the specification, in `lean`.
- maxminddb-golang, in the Go tests of this repository.
- libmaxminddb, in its test `t/conformance_lookup_t.c`.
