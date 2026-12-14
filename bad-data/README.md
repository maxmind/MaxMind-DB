These are corrupt databases that have been known to cause problems such as
segfaults or unhandled errors on one or more MaxMind DB reader implementations.
Implementations _should_ return an appropriate error or raise an exception on
these databases.

Some databases in this directory are valid. They test a limit that a reader
could reject by mistake. The notes below name each valid database, so a test
that expects an error for every file here must skip them.

Databases are organized into subdirectories named after the reader
implementation that exposed the issue (e.g., `libmaxminddb/`).

Note: `libmaxminddb/libmaxminddb-uint64-max-epoch.mmdb` contains a valid
database structure with `build_epoch` set to `UINT64_MAX`. It may not produce a
reader error but can cause overflow in time type conversions.

Note: the databases below are valid. They have metadata that the spec permits
and that a reader could reject by mistake. A reader should open them, and a
lookup of `1.2.3.4` should give `{"ip": "test"}`:

- `libmaxminddb/libmaxminddb-metadata-no-languages.mmdb` has no `languages` key.
  The key is optional. The result must be the same as for an empty array.
- `libmaxminddb/libmaxminddb-metadata-no-description.mmdb` has no `description`
  key. The key is optional. The result must be the same as for an empty map.
- `libmaxminddb/libmaxminddb-zero-epoch.mmdb` has a `build_epoch` of 0.

Note: the databases below repeat a key in the metadata. The spec requires unique
metadata keys, so readers should reject them. They do not crash a reader, but a
reader that keeps the first value and a reader that keeps the last value see
different metadata. The spec also requires unique keys in the maps of the data
section, but there a reader is not always required to reject a repeated key. See
the spec.

- `libmaxminddb/libmaxminddb-repeated-metadata-key.mmdb` repeats the top-level
  key `database_type`.
- `libmaxminddb/libmaxminddb-repeated-node-count.mmdb` repeats the top-level key
  `node_count`, which sets the size of the search tree.
- `libmaxminddb/libmaxminddb-repeated-pointer-key.mmdb` repeats `database_type`
  through a pointer to the first key string.
- `libmaxminddb/libmaxminddb-repeated-description-key.mmdb` repeats the language
  key `en` in the `description` map. The top-level keys are unique.

Note: the databases below test where the data section ends. The data section
ends where the last metadata marker starts, so a reader must not read the marker
or the metadata as data. Each database that has a search tree has one node with
24-bit records.

These databases are valid. A reader should open them, and a lookup of `1.2.3.4`
should give the result shown:

- `libmaxminddb/libmaxminddb-data-section-empty.mmdb` has no data section bytes.
  Both records are empty, so the lookup finds no record.
- `libmaxminddb/libmaxminddb-data-section-1-byte.mmdb` has the empty map `{}`.
- `libmaxminddb/libmaxminddb-data-section-2-bytes.mmdb` has the string `"a"`.
- `libmaxminddb/libmaxminddb-data-ends-at-metadata-marker.mmdb` has the bytes
  value `ab`, which ends where the marker starts.
- `libmaxminddb/libmaxminddb-data-contains-metadata-marker.mmdb` has a bytes
  value of 14 bytes whose content is a metadata marker (`\xab\xcd\xef` and then
  `MaxMind.com`). Only the last marker in the file starts the metadata.

These databases open, but a lookup of `1.2.3.4` should fail when the reader
decodes the data:

- `libmaxminddb/libmaxminddb-data-section-truncated-size.mmdb` has a 2-byte data
  section. Its string has a size that needs three more size bytes.
- `libmaxminddb/libmaxminddb-data-extends-into-metadata-marker.mmdb` has a bytes
  value that claims one byte more than the data section holds.
- `libmaxminddb/libmaxminddb-pointer-into-metadata.mmdb` has a pointer to the
  first metadata byte.
- `libmaxminddb/libmaxminddb-boolean-size-2.mmdb` has a boolean with a size
  of 2. The size field of a boolean holds its value, so only 0 and 1 are valid.

In `libmaxminddb/libmaxminddb-record-points-at-metadata-marker.mmdb`, the right
record points at the metadata marker. A lookup of `128.0.0.1` should fail with a
corrupt search tree error. A decode error is not sufficient, because a reader
that follows the record gets one when it decodes the marker bytes.

Readers should not open these databases:

- `libmaxminddb/libmaxminddb-no-data-separator.mmdb` has no separator between
  the search tree and the metadata marker.
- `libmaxminddb/libmaxminddb-short-data-separator.mmdb` has a separator of 8
  bytes, not 16.
- `libmaxminddb/libmaxminddb-no-search-tree.mmdb` has only the metadata marker
  and valid metadata.
- `libmaxminddb/libmaxminddb-metadata-truncated-size.mmdb` has only the metadata
  marker and a 2-byte metadata section. Its string has a size that needs three
  more size bytes.

Note: `libmaxminddb/libmaxminddb-search-tree-deeper-than-address.mmdb` is an
IPv4 database with a search tree of 34 nodes. Both records of each node except
the last point to the next node, so a lookup uses all 32 bits of the address and
still ends on a search node. Both records of the last node are empty. Each
lookup should fail with a corrupt search tree error.

Note: `libmaxminddb/libmaxminddb-pointers-to-scalars.mmdb` is a valid IPv4
database in which pointers refer to a boolean and to a uint16. A reader that
decodes a pointer and then its target into the same value must not keep the size
or the bytes of the pointer in the result. In libmaxminddb, the boolean showed
the kept bytes and the uint16 showed the kept size. A lookup should give these
results:

- `0.0.0.0` gives the map `{"boolean": false, "uint16": 0, "array": [0]}`. Each
  value in the map and in the array is a pointer.
- `128.0.0.0` gives `false`. The record points at a pointer.
- `192.0.0.0` gives `0`. The record points at a pointer.
- `64.0.0.0` has no record.

This database is valid for lookups only. Its data section has bytes that no
record or pointer refers to, and two records point at values inside the map. A
check of the whole data section, such as `Verify()` in maxminddb-golang, can
reject it.

Note: the databases below have the data record `{"ip": value, "after": "test"}`,
where the value has a type that the spec does not define or that it deprecates.
Each database opens, and a lookup of any IPv4 address finds the record. Readers
should return an error when they decode the record, and when they skip the value
to read `after`. The spec does not expect readers to support the two deprecated
types. A reader that does support them does not return an error for those two
databases.

- `libmaxminddb/libmaxminddb-extended-type-0.mmdb` has a value with extended
  type byte 0. The spec uses the extended type byte only for types 8 and up. A
  reader that adds 7 to the byte without a check reads the value as a map.
- `libmaxminddb/libmaxminddb-extended-type-9.mmdb` has a value with extended
  type byte 9. The spec defines no type 16.
- `libmaxminddb/libmaxminddb-container-type.mmdb` has a value of the deprecated
  data cache container type (12).
- `libmaxminddb/libmaxminddb-end-marker-type.mmdb` has a value of the deprecated
  end marker type (13).

Note: `libmaxminddb/libmaxminddb-major-version-3.mmdb` has
`binary_format_major_version` 3. Before that key, its metadata has the key `new`
with a value of extended type byte 9, which the version 2 format does not
define. A reader that checks the major version should report an unsupported
version, not invalid data. To do that, it must read the major version before it
reports the value of `new` as invalid.

Note: the databases below have a map with a key that is not a UTF-8 string. The
spec requires map keys to be UTF-8 strings, so readers should return an error. A
reader that reads such a key as a string can read the wrong data.

- `libmaxminddb/libmaxminddb-non-string-map-key.mmdb` has the data record
  `{1: "test"}`, where the key is a `uint16`.
- `libmaxminddb/libmaxminddb-non-string-bytes-map-key.mmdb` has a data record
  with one key, which is the `bytes` value `ip`, and the value `"test"`. A
  reader that checks only that the decoded key is a string of its language can
  accept this key.
- `libmaxminddb/libmaxminddb-non-string-nested-map-key.mmdb` has the data record
  `{"map": {1: "test"}, "after": "test"}`, where the key 1 is a `uint16`.
- `libmaxminddb/libmaxminddb-non-string-pointer-map-key.mmdb` has a data record
  with one key, which is a pointer to the `uint16` 1, and the value `"test"`.
- `libmaxminddb/libmaxminddb-non-string-description-key.mmdb` has the
  `description` map `{1: "Test"}`, where the key is a `uint16`. Readers should
  reject the database when they open it.

The first four databases open, and a lookup of any IPv4 address finds the
record. Readers should return an error when they decode the record. They should
also return an error for a path lookup that reads or skips the map with the bad
key. In the nested database, a lookup of `after` skips that map. A lookup of
`map` alone does not read its keys, so it can succeed.

If you find a corrupt test-sized database that crashes a MMDB reader library,
please feel free to add it here by creating a pull request.
