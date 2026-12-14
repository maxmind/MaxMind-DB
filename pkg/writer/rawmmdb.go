package writer

// Raw MMDB binary encoding helpers.
//
// This is a Go port of libmaxminddb's t/mmdb_test_writer.h, extended with
// large-size (case-31) encoding and complete database builders for crafting
// intentionally malformed MMDB files that cannot be created through mmdbwriter.

import (
	"encoding/binary"
	"fmt"
)

const (
	metadataMarker              = "\xab\xcd\xefMaxMind.com"
	dataSeparatorSize           = 16
	maximumSizeCode30           = 65820
	minimumSizeCode31           = maximumSizeCode30 + 1
	maximumDataStructureSize    = minimumSizeCode31 + (1 << 24) - 1
	maximum24BitSearchTreeValue = 1<<24 - 1
)

var (
	metadataKeysStandard = []string{
		"binary_format_major_version",
		"binary_format_minor_version",
		"build_epoch",
		"database_type",
		"description",
		"ip_version",
		"languages",
		"node_count",
		"record_size",
	}
	metadataKeysEmptyMapLast = []string{
		"binary_format_major_version",
		"binary_format_minor_version",
		"build_epoch",
		"database_type",
		"ip_version",
		"languages",
		"node_count",
		"record_size",
		"description",
	}
	metadataKeysEmptyArrayLast = []string{
		"binary_format_major_version",
		"binary_format_minor_version",
		"build_epoch",
		"database_type",
		"description",
		"ip_version",
		"node_count",
		"record_size",
		"languages",
	}
)

// writeMap writes a map control byte (type 7). Sizes above 28 use the extended
// size forms, which take one to three more bytes.
func writeMap(buf []byte, size int) int {
	if size < 0 || size > maximumDataStructureSize {
		panic(fmt.Sprintf(
			"map size %d is outside the supported range 0..%d",
			size,
			maximumDataStructureSize,
		))
	}
	switch {
	case size <= 28:
		buf[0] = (7 << 5) | byte(size&0x1F)
		return 1
	case size <= 284:
		buf[0] = (7 << 5) | 29
		buf[1] = byte(size - 29)
		return 2
	case size <= maximumSizeCode30:
		buf[0] = (7 << 5) | 30
		encoded := size - 285
		buf[1] = byte((encoded >> 8) & 0xFF)
		buf[2] = byte(encoded & 0xFF)
		return 3
	default:
		return writeLargeMap(buf, uint32(size))
	}
}

// writeString writes a string value (type 2). It delegates the control byte to
// writeScalar so strings longer than 28 bytes get the extended size forms
// instead of a truncated size.
func writeString(buf []byte, s string) int {
	pos := writeScalar(buf, len(s), scalarTypeString)
	copy(buf[pos-len(s):pos], s)
	return pos
}

// writeUint16 writes a uint16 value (type 5, 2 bytes).
func writeUint16(buf []byte, v uint16) int {
	buf[0] = (5 << 5) | 2
	binary.BigEndian.PutUint16(buf[1:], v)
	return 3
}

// writeUint32 writes a uint32 value (type 6, 4 bytes).
func writeUint32(buf []byte, v uint32) int {
	buf[0] = (6 << 5) | 4
	binary.BigEndian.PutUint32(buf[1:], v)
	return 5
}

// writeUint64 writes a uint64 value (extended type 9, 8 bytes).
func writeUint64(buf []byte, v uint64) int {
	buf[0] = (0 << 5) | 8
	buf[1] = 2 // extended type: 7 + 2 = 9 (uint64)
	binary.BigEndian.PutUint64(buf[2:], v)
	return 10
}

// writeMetaKey writes a metadata key as a string.
func writeMetaKey(buf []byte, key string) int {
	return writeString(buf, key)
}

// writeLargeArray writes an array control byte (extended type 11) with
// case-31 size encoding for sizes > 65820.
func writeLargeArray(buf []byte, size uint32) int {
	if size < minimumSizeCode31 || size > maximumDataStructureSize {
		panic(fmt.Sprintf(
			"array size %d is outside the case-31 range %d..%d",
			size,
			minimumSizeCode31,
			maximumDataStructureSize,
		))
	}
	adjusted := size - minimumSizeCode31
	buf[0] = (0 << 5) | 31 // extended type, size = case 31
	buf[1] = 4             // extended type: 7 + 4 = 11 (array)
	buf[2] = byte((adjusted >> 16) & 0xFF)
	buf[3] = byte((adjusted >> 8) & 0xFF)
	buf[4] = byte(adjusted & 0xFF)
	return 5
}

// writeLargeMap writes a map control byte (type 7) with case-31 size
// encoding for sizes > 65820.
func writeLargeMap(buf []byte, size uint32) int {
	if size < minimumSizeCode31 || size > maximumDataStructureSize {
		panic(fmt.Sprintf(
			"map size %d is outside the case-31 range %d..%d",
			size,
			minimumSizeCode31,
			maximumDataStructureSize,
		))
	}
	adjusted := size - minimumSizeCode31
	buf[0] = (7 << 5) | 31 // type 7 (map), size = case 31
	buf[1] = byte((adjusted >> 16) & 0xFF)
	buf[2] = byte((adjusted >> 8) & 0xFF)
	buf[3] = byte(adjusted & 0xFF)
	return 4
}

// writeEmptyArray writes a zero-length array (extended type 11).
func writeEmptyArray(buf []byte) int {
	buf[0] = 0 // extended type, size 0
	buf[1] = 4 // 7 + 4 = 11 (array)
	return 2
}

// writeSearchTree writes a 1-node search tree with 24-bit records,
// both pointing to the data section.
func writeSearchTree(buf []byte, recordValue uint32) int {
	return writeSearchTreeRecords(buf, recordValue, recordValue)
}

// writeSearchTreeRecords writes one search-tree node with 24-bit records where
// the left and right records can hold different values.
func writeSearchTreeRecords(buf []byte, leftRecord, rightRecord uint32) int {
	if leftRecord > maximum24BitSearchTreeValue || rightRecord > maximum24BitSearchTreeValue {
		panic(fmt.Sprintf(
			"search-tree record values %d and %d must fit in 24 bits",
			leftRecord,
			rightRecord,
		))
	}
	buf[0] = byte((leftRecord >> 16) & 0xFF)
	buf[1] = byte((leftRecord >> 8) & 0xFF)
	buf[2] = byte(leftRecord & 0xFF)
	buf[3] = byte((rightRecord >> 16) & 0xFF)
	buf[4] = byte((rightRecord >> 8) & 0xFF)
	buf[5] = byte(rightRecord & 0xFF)
	return 6
}

func writeMetadataBlockWithKeyOrder(
	buf []byte,
	nodeCount uint32,
	buildEpoch uint64,
	ipVersion uint16,
	keys []string,
) int {
	return writeMetadataBlockWithEntries(
		buf,
		metadataEntries(nodeCount, buildEpoch, ipVersion, keys),
	)
}

// writeMetadataBlock writes the metadata marker followed by a standard
// metadata map with the given parameters.
func writeMetadataBlock(buf []byte, nodeCount uint32, buildEpoch uint64) int {
	return writeMetadataBlockWithKeyOrder(buf, nodeCount, buildEpoch, 4, metadataKeysStandard)
}

// buildOversizedArrayDB creates a complete MMDB with an array claiming
// 1,000,000 elements but containing only 2 actual entries.
func buildOversizedArrayDB() []byte {
	const nodeCount = 1
	const recordValue = nodeCount + 16

	buf := make([]byte, 1024)
	pos := 0

	pos += writeSearchTree(buf[pos:], recordValue)

	// 16-byte null separator
	pos += dataSeparatorSize

	// Data: array claiming 1M elements, only 2 strings present
	pos += writeLargeArray(buf[pos:], 1_000_000)
	pos += writeString(buf[pos:], "x")
	pos += writeString(buf[pos:], "y")

	pos += writeMetadataBlock(buf[pos:], nodeCount, 1_000_000_000)

	return buf[:pos]
}

// buildOversizedMapDB creates a complete MMDB with a map claiming
// 1,000,000 entries but containing only 1 key-value pair.
func buildOversizedMapDB() []byte {
	const nodeCount = 1
	const recordValue = nodeCount + 16

	buf := make([]byte, 1024)
	pos := 0

	pos += writeSearchTree(buf[pos:], recordValue)

	// 16-byte null separator
	pos += dataSeparatorSize

	// Data: map claiming 1M entries, only 1 k/v pair present
	pos += writeLargeMap(buf[pos:], 1_000_000)
	pos += writeString(buf[pos:], "k")
	pos += writeString(buf[pos:], "v")

	pos += writeMetadataBlock(buf[pos:], nodeCount, 1_000_000_000)

	return buf[:pos]
}

// buildUint64MaxEpochDB creates a complete MMDB with build_epoch set to
// UINT64_MAX (18446744073709551615). The database is structurally valid
// but the extreme epoch value can cause overflow in time conversions.
func buildUint64MaxEpochDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, _ uint64) int {
		return writeMetadataBlock(buf, nodeCount, ^uint64(0))
	})
}

// writeMetadataBlockEmptyMapLast writes a metadata block where the last field
// is "description" (an empty map). This triggers the off-by-one bug where
// offset_to_next == data_section_size for a 0-length container.
func writeMetadataBlockEmptyMapLast(buf []byte, nodeCount uint32, buildEpoch uint64) int {
	return writeMetadataBlockWithKeyOrder(
		buf,
		nodeCount,
		buildEpoch,
		4,
		metadataKeysEmptyMapLast,
	)
}

// writeMetadataBlockEmptyArrayLast writes a metadata block where the last
// field is "languages" (an empty array).
func writeMetadataBlockEmptyArrayLast(buf []byte, nodeCount uint32, buildEpoch uint64) int {
	return writeMetadataBlockWithKeyOrder(
		buf,
		nodeCount,
		buildEpoch,
		4,
		metadataKeysEmptyArrayLast,
	)
}

// buildEmptyMapLastInMetadataDB creates a valid MMDB where the metadata
// map's last field is "description" (an empty map {}). This reproduces the
// off-by-one bug in get_entry_data_list() where offset == data_section_size
// is incorrectly rejected for 0-length containers.
func buildEmptyMapLastInMetadataDB() []byte {
	return buildSimpleDB(writeMetadataBlockEmptyMapLast)
}

// buildMetadataMarkerOnlyDB returns a file that contains only the metadata
// marker (\xab\xcd\xefMaxMind.com) with no metadata bytes following.
// Readers should reject this as invalid metadata rather than allowing a
// zero-length metadata section to reach the decoder.
func buildMetadataMarkerOnlyDB() []byte {
	return []byte(metadataMarker)
}

// buildSeparatorRecordDB creates a complete 1-node MMDB where the left and
// right records of node 0 hold the given values. With nodeCount = 1, any
// record value in the half-open range [2, 17) points into the 16-byte
// separator between the search tree and data section. Readers should reject
// such records as a corrupt search tree rather than exposing them as data
// entries with underflowed offsets.
func buildSeparatorRecordDB(leftRecord, rightRecord uint32) []byte {
	// The data is the map {"ip": "test"}, so a valid record (nodeCount + 16)
	// can resolve to a real entry.
	return buildDataSectionDB(leftRecord, rightRecord, dataSeparatorSize, "\xe1\x42ip\x44test")
}

// buildSeparatorRecordMinLeftDB creates an MMDB whose node 0 left record
// equals nodeCount + 1 (the first byte of the data section separator).
func buildSeparatorRecordMinLeftDB() []byte {
	const nodeCount = 1
	const validRecord = nodeCount + dataSeparatorSize
	return buildSeparatorRecordDB(nodeCount+1, validRecord)
}

// buildSeparatorRecordMinRightDB creates an MMDB whose node 0 right record
// equals nodeCount + 1. The left record is valid, so this exercises the
// right-record-corruption path independently.
func buildSeparatorRecordMinRightDB() []byte {
	const nodeCount = 1
	const validRecord = nodeCount + dataSeparatorSize
	return buildSeparatorRecordDB(validRecord, nodeCount+1)
}

// buildSeparatorRecordMaxLeftDB creates an MMDB whose node 0 left record
// equals nodeCount + 15 (the last byte of the data section separator),
// exercising the upper boundary of the invalid range.
func buildSeparatorRecordMaxLeftDB() []byte {
	const nodeCount = 1
	const validRecord = nodeCount + dataSeparatorSize
	return buildSeparatorRecordDB(nodeCount+dataSeparatorSize-1, validRecord)
}

// buildEmptyArrayLastInMetadataDB creates a valid MMDB where the metadata
// map's last field is "languages" (an empty array []). Tests the array
// validation path of the same off-by-one bug.
func buildEmptyArrayLastInMetadataDB() []byte {
	return buildSimpleDB(writeMetadataBlockEmptyArrayLast)
}

// buildCorruptSearchTreeDB creates a complete MMDB where the metadata claims
// node_count = 100 but the actual search tree has only 1 node worth of real
// data (6 bytes for 24-bit records). The file is padded so MMDB_open
// succeeds (it validates file_size >= search_tree_size + separator), but
// MMDB_read_node with a node_number like 50 reads zeroed memory and should
// return MMDB_CORRUPT_SEARCH_TREE_ERROR.
func buildCorruptSearchTreeDB() []byte {
	const fakeNodeCount = 100
	const recordSize = 24
	// fakeNodeCount * (recordSize/4) = bytes in the fake search tree
	const fakeSearchTreeSize = fakeNodeCount * (recordSize / 4)
	const recordValue = fakeNodeCount + 16

	// Allocate enough for the fake tree + separator + data + metadata
	buf := make([]byte, fakeSearchTreeSize+dataSeparatorSize+1024)
	pos := 0

	// Write 1 real node at position 0; rest stays zeroed
	writeSearchTree(buf[pos:], recordValue)
	pos = fakeSearchTreeSize // skip to end of the fake tree

	// 16-byte null separator
	pos += dataSeparatorSize

	// Data: a simple map
	pos += writeMap(buf[pos:], 1)
	pos += writeString(buf[pos:], "ip")
	pos += writeString(buf[pos:], "test")

	// Metadata claims 100 nodes
	pos += writeMetadataBlock(buf[pos:], fakeNodeCount, 1_000_000_000)

	return buf[:pos]
}

// buildRepeatedMetadataKeyDB creates an MMDB whose metadata map has a second
// database_type key with the value "Other". A reader that keeps the first
// value sees "Test", and a reader that keeps the last value sees "Other".
// Readers should reject the database.
func buildRepeatedMetadataKeyDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		entries := metadataEntries(nodeCount, buildEpoch, 4, metadataKeysStandard)
		entries = append(entries, metadataEntry{
			key:   "database_type",
			write: func(b []byte) int { return writeString(b, "Other") },
		})
		return writeMetadataBlockWithEntries(buf, entries)
	})
}

// buildRepeatedNodeCountDB creates an MMDB whose metadata map has a second
// node_count key with a different value. node_count sets the size of the
// search tree, so a reader that checks bounds with one value and reads the
// tree with the other can read the wrong bytes. Readers should reject the
// database.
func buildRepeatedNodeCountDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		entries := metadataEntries(nodeCount, buildEpoch, 4, metadataKeysStandard)
		entries = append(entries, metadataEntry{
			key:   "node_count",
			write: func(b []byte) int { return writeUint32(b, nodeCount+1) },
		})
		return writeMetadataBlockWithEntries(buf, entries)
	})
}

// buildRepeatedPointerKeyDB creates an MMDB whose metadata map has a second
// database_type key with the value "Other". The second key is a pointer to the
// first key string, so a check that compares only the raw key bytes misses the
// repeat. Readers should reject the database.
func buildRepeatedPointerKeyDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		entries := metadataEntries(nodeCount, buildEpoch, 4, metadataKeysStandard)
		entries = append(entries, metadataEntry{
			key:        "database_type",
			pointerKey: true,
			write:      func(b []byte) int { return writeString(b, "Other") },
		})
		return writeMetadataBlockWithEntries(buf, entries)
	})
}

// buildRepeatedDescriptionKeyDB creates an MMDB whose description map has
// the key "en" two times, with different values. Its languages array is
// ["en"]. Readers should reject the
// database.
func buildRepeatedDescriptionKeyDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		entries := metadataEntries(nodeCount, buildEpoch, 4, metadataKeysStandard)
		replaceMetadataValue(entries, "description", writeRepeatedDescription)
		// List the description language, so the repeated key is the only
		// problem in the database.
		replaceMetadataValue(entries, "languages", func(b []byte) int {
			pos := writeArrayHeader(b, 1)
			return pos + writeString(b[pos:], "en")
		})
		return writeMetadataBlockWithEntries(buf, entries)
	})
}

// buildNonStringMapKeyDB creates an MMDB whose data record is a map with a
// uint16 key, {1: "test"}. The spec requires map keys to be UTF-8 strings.
// Readers should open the database and return an error when they decode the
// record or look up a path in it.
func buildNonStringMapKeyDB() []byte {
	return buildDBWithRecord(func(buf []byte) int {
		return writeNonStringKeyMap(buf, "test")
	}, writeMetadataBlock)
}

// buildNonStringBytesMapKeyDB creates an MMDB whose data record is a map with
// a bytes key, {<the bytes "ip">: "test"}. A reader that checks only that the
// decoded key is a string of its language can accept a bytes key. Readers
// should open the database and return an error when they decode the record or
// look up a path in it.
func buildNonStringBytesMapKeyDB() []byte {
	return buildDBWithRecord(func(buf []byte) int {
		const key = "ip"

		pos := writeMap(buf, 1)
		// writeScalar writes the control byte and a zeroed payload.
		end := pos + writeScalar(buf[pos:], len(key), scalarTypeBytes)
		copy(buf[end-len(key):end], key)
		return end + writeString(buf[end:], "test")
	}, writeMetadataBlock)
}

// buildNonStringNestedMapKeyDB creates an MMDB whose data record is
// {"map": {1: "test"}, "after": "test"}. The nested map has a uint16 key.
// Readers should open the database and return an error when they decode the
// record, and when they skip the nested map to read "after". A path lookup
// that finds "map" and does not decode it does not read the keys of the nested
// map.
func buildNonStringNestedMapKeyDB() []byte {
	return buildDBWithRecord(func(buf []byte) int {
		pos := writeMap(buf, 2)
		pos += writeString(buf[pos:], "map")
		pos += writeNonStringKeyMap(buf[pos:], "test")
		pos += writeString(buf[pos:], "after")
		return pos + writeString(buf[pos:], "test")
	}, writeMetadataBlock)
}

// buildNonStringPointerMapKeyDB creates an MMDB whose data record is a map
// with one key, and the key is a pointer to a uint16: {<pointer to 1>:
// "test"}. Readers should open the database and return an error when they
// decode the record or look up a path in it.
func buildNonStringPointerMapKeyDB() []byte {
	return buildDBWithRecord(func(buf []byte) int {
		// The uint16 follows the map, at this data section offset.
		const keyOffset = 8

		pos := writeMap(buf, 1)
		pos += copy(buf[pos:], writeDataPointer(keyOffset))
		pos += writeString(buf[pos:], "test")
		if pos != keyOffset {
			panic(fmt.Sprintf("the map ends at %d, not at %d", pos, keyOffset))
		}
		return pos + writeUint16(buf[pos:], 1)
	}, writeMetadataBlock)
}

// buildNonStringDescriptionKeyDB creates an MMDB whose description map has a
// uint16 key, {1: "Test"}. Readers should reject the database.
func buildNonStringDescriptionKeyDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		entries := metadataEntries(nodeCount, buildEpoch, 4, metadataKeysStandard)
		replaceMetadataValue(entries, "description", func(b []byte) int {
			return writeNonStringKeyMap(b, "Test")
		})
		return writeMetadataBlockWithEntries(buf, entries)
	})
}

// buildExtendedTypeDB creates an MMDB whose data record is
// {"ip": value, "after": "test"}. The value has a control byte of 0x00 and the
// given extended type byte, and its size is 0. A reader that does no check
// computes the type as 7 plus that byte, which is not correct for byte 0 and
// gives no defined type for byte 9. Readers should open the database and
// return an error when they decode the record, and when they skip the value
// to read "after".
func buildExtendedTypeDB(extendedType byte) []byte {
	return buildDBWithRecord(func(buf []byte) int {
		pos := writeMap(buf, 2)
		pos += writeString(buf[pos:], "ip")
		buf[pos] = 0x00
		buf[pos+1] = extendedType
		pos += 2
		pos += writeString(buf[pos:], "after")
		return pos + writeString(buf[pos:], "test")
	}, writeMetadataBlock)
}

// buildMajorVersion3DB creates an MMDB whose metadata has
// binary_format_major_version 3. Before that key, the metadata has the key
// "new" with a value of extended type byte 9, which the version 2 format does
// not define. Readers should report an unsupported format version, not
// invalid data.
func buildMajorVersion3DB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		entries := metadataEntries(nodeCount, buildEpoch, 4, metadataKeysStandard)
		replaceMetadataValue(entries, "binary_format_major_version", func(b []byte) int {
			return writeUint16(b, 3)
		})
		entries = append([]metadataEntry{{key: "new", write: func(b []byte) int {
			b[0] = 0x00
			b[1] = 0x09
			return 2
		}}}, entries...)
		return writeMetadataBlockWithEntries(buf, entries)
	})
}

// buildMetadataWithoutKeyDB creates a valid MMDB whose metadata map does not
// have the given key. The key must be languages or description, which the spec
// makes optional. Readers should open the database.
func buildMetadataWithoutKeyDB(omit string) []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, buildEpoch uint64) int {
		keys := make([]string, 0, len(metadataKeysStandard))
		for _, key := range metadataKeysStandard {
			if key != omit {
				keys = append(keys, key)
			}
		}
		if len(keys) != len(metadataKeysStandard)-1 {
			panic("no standard metadata key is " + omit)
		}
		return writeMetadataBlockWithKeyOrder(buf, nodeCount, buildEpoch, 4, keys)
	})
}

// buildZeroEpochDB creates a valid MMDB with build_epoch set to 0. The spec
// permits each value. Readers should open the database.
func buildZeroEpochDB() []byte {
	return buildSimpleDB(func(buf []byte, nodeCount uint32, _ uint64) int {
		return writeMetadataBlock(buf, nodeCount, 0)
	})
}

func buildSimpleDB(metadataWriter func([]byte, uint32, uint64) int) []byte {
	return buildDBWithRecord(func(buf []byte) int {
		// A simple map with one string entry
		pos := writeMap(buf, 1)
		pos += writeString(buf[pos:], "ip")
		return pos + writeString(buf[pos:], "test")
	}, metadataWriter)
}

// buildDBWithRecord creates an MMDB with one search-tree node. Both of its
// records point to the data record that recordWriter writes.
func buildDBWithRecord(
	recordWriter func([]byte) int,
	metadataWriter func([]byte, uint32, uint64) int,
) []byte {
	const nodeCount = 1
	const recordValue = nodeCount + 16
	const buildEpoch = 1_000_000_000

	buf := make([]byte, 1024)
	pos := 0

	pos += writeSearchTree(buf[pos:], recordValue)

	// 16-byte null separator
	pos += dataSeparatorSize

	pos += recordWriter(buf[pos:])

	pos += metadataWriter(buf[pos:], nodeCount, buildEpoch)

	return buf[:pos]
}

// replaceMetadataValue sets the value writer of the entry with the given key.
// It panics if no entry has the key, so a builder cannot silently write a
// database without the case it is meant to contain.
func replaceMetadataValue(entries []metadataEntry, key string, write func([]byte) int) {
	for i := range entries {
		if entries[i].key == key {
			entries[i].write = write
			return
		}
	}
	panic("no metadata entry has the key " + key)
}

// writeRepeatedDescription writes {"en": "Test", "en": "Other"}.
func writeRepeatedDescription(buf []byte) int {
	pos := writeMap(buf, 2)
	pos += writeString(buf[pos:], "en")
	pos += writeString(buf[pos:], "Test")
	pos += writeString(buf[pos:], "en")
	pos += writeString(buf[pos:], "Other")
	return pos
}

// writeNonStringKeyMap writes {1: value}, where the key is a uint16.
func writeNonStringKeyMap(buf []byte, value string) int {
	pos := writeMap(buf, 1)
	pos += writeUint16(buf[pos:], 1)
	return pos + writeString(buf[pos:], value)
}

// metadataEntry is one key of the metadata map and the function that writes
// its value. If pointerKey is true, the key is written as a pointer to the
// first key with the same name.
type metadataEntry struct {
	key        string
	pointerKey bool
	write      func([]byte) int
}

// metadataEntries returns the standard value writer for each key, in the
// order of keys.
func metadataEntries(
	nodeCount uint32,
	buildEpoch uint64,
	ipVersion uint16,
	keys []string,
) []metadataEntry {
	valueWriters := map[string]func([]byte) int{
		"binary_format_major_version": func(b []byte) int { return writeUint16(b, 2) },
		"binary_format_minor_version": func(b []byte) int { return writeUint16(b, 0) },
		"build_epoch":                 func(b []byte) int { return writeUint64(b, buildEpoch) },
		"database_type":               func(b []byte) int { return writeString(b, "Test") },
		"description":                 func(b []byte) int { return writeMap(b, 0) },
		"ip_version":                  func(b []byte) int { return writeUint16(b, ipVersion) },
		"languages":                   writeEmptyArray,
		"node_count":                  func(b []byte) int { return writeUint32(b, nodeCount) },
		"record_size":                 func(b []byte) int { return writeUint16(b, 24) },
	}

	entries := make([]metadataEntry, 0, len(keys))
	for _, key := range keys {
		valueWriter, ok := valueWriters[key]
		if !ok {
			panic("unknown metadata key: " + key)
		}
		entries = append(entries, metadataEntry{key: key, write: valueWriter})
	}
	return entries
}

// writeMetadataBlockWithEntries writes the metadata marker followed by a map
// with the given entries. Entries can repeat a key.
func writeMetadataBlockWithEntries(buf []byte, entries []metadataEntry) int {
	pos := 0

	copy(buf[pos:], metadataMarker)
	pos += len(metadataMarker)

	metadataStart := pos
	pos += writeMap(buf[pos:], len(entries))

	keyOffsets := map[string]int{}
	for _, entry := range entries {
		if entry.pointerKey {
			offset, ok := keyOffsets[entry.key]
			if !ok {
				panic("no earlier metadata key to point to: " + entry.key)
			}
			pos += copy(buf[pos:], writeDataPointer(offset))
		} else {
			if _, ok := keyOffsets[entry.key]; !ok {
				keyOffsets[entry.key] = pos - metadataStart
			}
			pos += writeMetaKey(buf[pos:], entry.key)
		}
		pos += entry.write(buf[pos:])
	}

	return pos
}

const (
	// dataSectionEmptyRecord is the record value for "no data" in the
	// 1-node databases that buildDataSectionDB creates.
	dataSectionEmptyRecord = 1
	// dataSectionFirstRecord is the record value that points to the first
	// byte of the data section in those databases.
	dataSectionFirstRecord = dataSectionEmptyRecord + dataSeparatorSize
	// truncatedSizeString is a string with a size code of 31. That code
	// needs three more size bytes, but only one follows.
	truncatedSizeString = "\x5f\x00"
)

// buildDataSectionDB creates a 1-node MMDB with the given records, a
// separator of separatorSize bytes, and the given data section bytes. The
// metadata marker follows the data directly, so these databases test that a
// reader ends the data section where the marker starts.
func buildDataSectionDB(leftRecord, rightRecord uint32, separatorSize int, data string) []byte {
	const nodeCount = 1

	buf := make([]byte, 1024)
	pos := writeSearchTreeRecords(buf, leftRecord, rightRecord)
	pos += separatorSize
	pos += copy(buf[pos:], data)
	pos += writeMetadataBlock(buf[pos:], nodeCount, 1_000_000_000)

	return buf[:pos]
}

// buildNoSearchTreeDB creates a file that has only the metadata marker and
// valid metadata. The metadata claims one node, but the file has no search
// tree and no separator. Readers should reject it.
func buildNoSearchTreeDB() []byte {
	buf := make([]byte, 1024)
	return buf[:writeMetadataBlock(buf, 1, 1_000_000_000)]
}

// buildDeepSearchTreeDB creates an IPv4 MMDB with a search tree of 34 nodes.
// Both records of each node except the last point to the next node, so a
// lookup uses all 32 bits of the address and still ends on a search node. Both
// records of the last node are empty. Readers should report
// a corrupt search tree and not treat the node number as a data pointer.
func buildDeepSearchTreeDB() []byte {
	const nodeCount = 34

	buf := make([]byte, 1024)
	pos := 0
	for node := uint32(1); node <= nodeCount; node++ {
		pos += writeSearchTreeRecords(buf[pos:], node, node)
	}
	pos += dataSeparatorSize
	pos += writeMap(buf[pos:], 0)
	pos += writeMetadataBlock(buf[pos:], nodeCount, 1_000_000_000)

	return buf[:pos]
}

const (
	// pointerTargetBooleanOffset and pointerTargetUint16Offset are the data
	// section offsets of the pointer targets in buildPointersToScalarsDB.
	// They are 0x100 or more, so the second byte of each pointer value is not
	// 0. A reader that stores the boolean over the pointer value keeps that
	// byte. A reader that stores the uint16 over it replaces that byte on a
	// little-endian host, so the uint16 target shows only a kept size.
	pointerTargetBooleanOffset = 0x100
	pointerTargetUint16Offset  = 0x102
)

// buildPointersToScalarsDB creates a valid IPv4 MMDB in which pointers refer
// to a boolean and to a uint16. The data section starts with the map
// {"boolean": false, "uint16": 0, "array": [0]}, and each value in it is a
// pointer. The search tree has three nodes:
//
//   - 0.0.0.0/2 has the map.
//   - 128.0.0.0/2 has the pointer to the boolean.
//   - 192.0.0.0/2 has the pointer to the uint16.
//
// 64.0.0.0/2 has no record. A reader that decodes a pointer and then its
// target into the same value must not keep the size or the bytes of the
// pointer in the result. The boolean target shows kept bytes, and the uint16
// target shows a kept size.
func buildPointersToScalarsDB() []byte {
	const nodeCount = 3

	data := make([]byte, pointerTargetUint16Offset+1)
	pos := writeMap(data, 3)
	pos += writeString(data[pos:], "boolean")
	booleanPointer := pos
	pos += copy(data[pos:], writeDataPointer(pointerTargetBooleanOffset))
	pos += writeString(data[pos:], "uint16")
	uint16Pointer := pos
	pos += copy(data[pos:], writeDataPointer(pointerTargetUint16Offset))
	pos += writeString(data[pos:], "array")
	pos += writeArrayHeader(data[pos:], 1)
	pos += copy(data[pos:], writeDataPointer(pointerTargetUint16Offset))
	if pos > pointerTargetBooleanOffset {
		panic(fmt.Sprintf(
			"the map ends at %d, after the pointer target at %d",
			pos,
			pointerTargetBooleanOffset,
		))
	}
	// A false boolean: extended type 14 with a size of 0.
	data[pointerTargetBooleanOffset] = 0
	data[pointerTargetBooleanOffset+1] = 14 - 7
	// A uint16 of 0 with a size of 0. It is the last byte of the data section,
	// so a reader that uses the size of the pointer for it reads a byte of the
	// metadata marker.
	data[pointerTargetUint16Offset] = 5 << 5

	buf := make([]byte, 1024)
	pos = writeSearchTreeRecords(buf, 1, 2)
	pos += writeSearchTreeRecords(buf[pos:], dataRecordValue24(nodeCount, 0), nodeCount)
	pos += writeSearchTreeRecords(
		buf[pos:],
		dataRecordValue24(nodeCount, booleanPointer),
		dataRecordValue24(nodeCount, uint16Pointer),
	)
	pos += dataSeparatorSize
	pos += copy(buf[pos:], data)
	pos += writeMetadataBlock(buf[pos:], nodeCount, 1_000_000_000)

	return buf[:pos]
}
