package writer

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"strings"
)

// The conformance cases for the data section. Each case is one field that is
// written here byte by byte, and the value that a reader must decode from it.
// The values are written by hand from the specification, in the canonical text
// form that conformance/README.md describes.

const (
	// ConformanceDecodeDir is the directory of the decode cases in the
	// conformance directory.
	ConformanceDecodeDir = "decode"

	// decodeError is the text of a case that a reader must reject.
	decodeError = "error"

	// The fields that the pointer cases point to. They are the first bytes of
	// the data section, so each one has a fixed offset:
	//
	//	 0  the string "test"
	//	 5  the map {"k": "v"}
	//	10  the uint16 42
	//	12  a pointer to offset 0
	//	14  the bytes value ee
	decodeTargets = "\x44test" + "\xe1\x41k\x41v" + "\xa1\x2a" + "\x20\x00" + "\x81\xee"

	// The cases for the pointer sizes need fields at these two offsets. A
	// pointer of two bytes holds a value up to 2047. A pointer of three
	// bytes holds a value from 2048.
	decodeLastTwoByteTarget    = 2047
	decodeFirstThreeByteTarget = 2048
)

// DecodeVector is one line of the vectors file for the decode cases. Dump is
// the canonical text of the value, or "error" if a reader must reject the
// data.
type DecodeVector struct {
	Database string `json:"database"`
	Address  string `json:"address"`
	Case     string `json:"case"`
	Dump     string `json:"dump"`
}

// decodeCase is one field and the value that it has.
type decodeCase struct {
	name string
	// field is the bytes of the field. Exactly one of field and fieldAt is
	// set.
	field string
	// fieldAt gives the bytes of a field that has its own offset in it.
	fieldAt func(offset int) string
	dump    string
}

func conformanceDecodeFiles() map[string][]byte {
	files := map[string][]byte{}
	var vectors bytes.Buffer
	encoder := json.NewEncoder(&vectors)

	for _, db := range decodeDatabases() {
		name := db.name + "-24.mmdb"
		lookup := lookupDatabase{name: db.name, ipVersion: 4, data: db.data}
		for i, c := range db.cases {
			// The case with the index i is in the network (i+1).0.0.0/8.
			//nolint:gosec // the offsets are small.
			lookup.networks = append(lookup.networks, lookupNetwork{
				prefix: fmt.Sprintf("%d.0.0.0/8", i+1),
				record: dataRecord(uint32(db.offsets[i])),
			})
			vector := DecodeVector{
				Database: name,
				Address:  fmt.Sprintf("%d.0.0.1", i+1),
				Case:     c.name,
				Dump:     c.dump,
			}
			if err := encoder.Encode(vector); err != nil {
				panic(err)
			}
		}
		files[name] = buildLookupDB(lookup, 24)
	}

	files[ConformanceVectorsFile] = vectors.Bytes()
	return files
}

type decodeDatabase struct {
	name    string
	cases   []decodeCase
	data    string
	offsets []int
}

func decodeDatabases() []decodeDatabase {
	// The data section of "values" is: the pointer targets, the value cases,
	// bytes to fill the section up to offset 2047, the two fields at the
	// offsets 2047 and 2048, and then the cases that need those fields or
	// their own offset.
	var values decodeDatabase
	values.name = "values"
	values.data = decodeTargets
	values.add(decodeValueCases()...)
	values.add(decodeErrorCases()...)
	values.fillTo(decodeLastTwoByteTarget)
	values.data += "\xe0"     // 2047: an empty map
	values.data += "\xa1\x09" // 2048: the uint16 9
	values.add(decodeOffsetCases()...)

	var long decodeDatabase
	long.name = "long-strings"
	long.add(decodeLongStringCases()...)

	return []decodeDatabase{values, long}
}

func (db *decodeDatabase) add(cases ...decodeCase) {
	for _, c := range cases {
		offset := len(db.data)
		db.cases = append(db.cases, c)
		db.offsets = append(db.offsets, offset)
		if c.fieldAt != nil {
			db.data += c.fieldAt(offset)
		} else {
			db.data += c.field
		}
	}
}

// fillTo adds a bytes field that ends at the given offset. No case uses it.
func (db *decodeDatabase) fillTo(offset int) {
	size := offset - len(db.data) - 3
	if size < 285 || size > 65820 {
		panic(fmt.Sprintf("cannot fill from %d to %d", len(db.data), offset))
	}
	// A bytes field with two size bytes.
	db.data += "\x9e" + string(binary.BigEndian.AppendUint16(nil, uint16(size-285))) +
		strings.Repeat("\x00", size)
	if len(db.data) != offset {
		panic("the fill does not end at the offset")
	}
}

func decodeValueCases() []decodeCase {
	return []decodeCase{
		// Strings and the size encodings.
		{name: "an empty string", field: "\x40", dump: "s:"},
		{name: "the string abc", field: "\x43abc", dump: "s:616263"},
		{
			name:  "a string of 3 characters in 9 bytes of UTF-8",
			field: "\x49\xc3\xa9\xe6\xbc\xa2\xf0\x9f\x98\x80",
			dump:  "s:c3a9e6bca2f09f9880",
		},
		{
			name:  "a string of 28 bytes, the largest size in the control byte",
			field: "\x5c" + strings.Repeat("a", 28),
			dump:  "s:" + strings.Repeat("61", 28),
		},
		{
			name:  "a string of 29 bytes, the smallest size with one size byte",
			field: "\x5d\x00" + strings.Repeat("a", 29),
			dump:  "s:" + strings.Repeat("61", 29),
		},
		{
			name:  "a string of 284 bytes, the largest size with one size byte",
			field: "\x5d\xff" + strings.Repeat("a", 284),
			dump:  "s:" + strings.Repeat("61", 284),
		},
		{
			name:  "a string of 285 bytes, the smallest size with two size bytes",
			field: "\x5e\x00\x00" + strings.Repeat("a", 285),
			dump:  "s:" + strings.Repeat("61", 285),
		},

		// Bytes.
		{name: "an empty bytes value", field: "\x80", dump: "y:"},
		{name: "a bytes value of 3 bytes", field: "\x83\x00\xff\x7f", dump: "y:00ff7f"},

		// Numbers. The text of a double or a float is its bits.
		{
			name:  "the double 1.5",
			field: "\x68\x3f\xf8\x00\x00\x00\x00\x00\x00",
			dump:  "d:3ff8000000000000",
		},
		{name: "the float 1.5", field: "\x04\x08\x3f\xc0\x00\x00", dump: "f:3fc00000"},
		{name: "a uint16 of 0 with no bytes", field: "\xa0", dump: "u16:0"},
		{name: "a uint16 with one byte", field: "\xa1\x07", dump: "u16:7"},
		{name: "the largest uint16", field: "\xa2\xff\xff", dump: "u16:65535"},
		{name: "a uint16 with a leading zero byte", field: "\xa2\x00\x07", dump: "u16:7"},
		{name: "the largest uint32", field: "\xc4\xff\xff\xff\xff", dump: "u32:4294967295"},
		{name: "a uint32 with leading zero bytes", field: "\xc4\x00\x00\x00\x07", dump: "u32:7"},
		{name: "an int32 of 0 with no bytes", field: "\x00\x01", dump: "i32:0"},
		{name: "the int32 -1", field: "\x04\x01\xff\xff\xff\xff", dump: "i32:-1"},
		{name: "the smallest int32", field: "\x04\x01\x80\x00\x00\x00", dump: "i32:-2147483648"},
		{name: "the largest int32", field: "\x04\x01\x7f\xff\xff\xff", dump: "i32:2147483647"},
		{
			// "fields shorter than the maximum byte length are always
			// positive"
			name:  "an int32 of 3 bytes with the high bit set, which is positive",
			field: "\x03\x01\xff\xff\xff",
			dump:  "i32:16777215",
		},
		{name: "a uint64 of 0 with no bytes", field: "\x00\x02", dump: "u64:0"},
		{
			name:  "the largest uint64",
			field: "\x08\x02" + strings.Repeat("\xff", 8),
			dump:  "u64:18446744073709551615",
		},
		{
			name:  "a uint128 with one byte",
			field: "\x01\x03\x05",
			dump:  "u128:" + strings.Repeat("0", 31) + "5",
		},
		{
			name:  "the largest uint128",
			field: "\x10\x03" + strings.Repeat("\xff", 16),
			dump:  "u128:" + strings.Repeat("f", 32),
		},
		{name: "the boolean false", field: "\x00\x07", dump: "b:0"},
		{name: "the boolean true", field: "\x01\x07", dump: "b:1"},

		// Maps and arrays.
		{name: "an empty map", field: "\xe0", dump: "m{}"},
		{name: "an empty array", field: "\x00\x04", dump: "a[]"},
		{
			name:  "a map with a number and an array",
			field: "\xe2" + "\x41a" + "\xa1\x01" + "\x41b" + "\x02\x04" + "\x01\x07" + "\x41x",
			dump:  "m{s:61=u16:1,s:62=a[b:1,s:78]}",
		},
		{
			name:  "a map in an array in a map",
			field: "\xe1" + "\x41a" + "\x01\x04" + "\xe1" + "\x41b" + "\xe0",
			dump:  "m{s:61=a[m{s:62=m{}}]}",
		},
		{
			// For an extended type, the type byte is before the size byte.
			name:  "an array of 29 values, with the size byte after the type byte",
			field: "\x1d\x04\x00" + strings.Repeat("\xa1\x07", 29),
			dump:  "a[" + strings.TrimSuffix(strings.Repeat("u16:7,", 29), ",") + "]",
		},
		mapOf29Pairs(),

		// Pointers to the fields at the start of the data section.
		{name: "a pointer to a string", field: "\x20\x00", dump: "s:74657374"},
		{name: "a pointer to a map", field: "\x20\x05", dump: "m{s:6b=s:76}"},
		{
			// The field after a pointer starts after the bytes of the
			// pointer, not after its target.
			name:  "an array with three pointers and then a string",
			field: "\x04\x04" + "\x20\x00" + "\x20\x0a" + "\x20\x05" + "\x41z",
			dump:  "a[s:74657374,u16:42,m{s:6b=s:76},s:7a]",
		},
		{
			name:  "a map whose key is a pointer to a string",
			field: "\xe1" + "\x20\x00" + "\xa1\x01",
			dump:  "m{s:74657374=u16:1}",
		},
		{
			name:  "a map whose value is a pointer to a map",
			field: "\xe1" + "\x41a" + "\x20\x05",
			dump:  "m{s:61=m{s:6b=s:76}}",
		},
		{
			name:  "a pointer of 5 bytes to a near field",
			field: "\x38\x00\x00\x00\x0a",
			dump:  "u16:42",
		},
		{
			// "the last three bits of the control byte are ignored"
			name:  "a pointer of 5 bytes with the last three bits of the control byte set",
			field: "\x3f\x00\x00\x00\x0a",
			dump:  "u16:42",
		},
	}
}

// mapOf29Pairs returns a map with the keys "k00" through "k28". Each value is
// the uint16 0.
func mapOf29Pairs() decodeCase {
	var field strings.Builder
	field.WriteString("\xfd\x00")
	var pairs []string
	for i := range 29 {
		key := fmt.Sprintf("k%02d", i)
		field.WriteString("\x43" + key + "\xa0")
		pairs = append(pairs, fmt.Sprintf("s:%x=u16:0", key))
	}
	return decodeCase{
		name:  "a map of 29 pairs, with one size byte",
		field: field.String(),
		dump:  "m{" + strings.Join(pairs, ",") + "}",
	}
}

// decodeErrorCases returns fields that a reader must reject.
func decodeErrorCases() []decodeCase {
	return []decodeCase{
		{name: "a boolean with the size 2", field: "\x02\x07", dump: decodeError},
		{name: "the extended type byte 0", field: "\x00\x00", dump: decodeError},
		{name: "the extended type byte 9", field: "\x00\x09", dump: decodeError},
		{name: "the deprecated type 12", field: "\x00\x05", dump: decodeError},
		{name: "the deprecated type 13", field: "\x00\x06", dump: decodeError},
		{name: "a uint16 of 3 bytes", field: "\xa3\x00\x00\x01", dump: decodeError},
		{name: "a uint32 of 5 bytes", field: "\xc5\x00\x00\x00\x00\x01", dump: decodeError},
		{name: "an int32 of 5 bytes", field: "\x05\x01\x00\x00\x00\x00\x01", dump: decodeError},
		{
			name:  "a uint64 of 9 bytes",
			field: "\x09\x02" + strings.Repeat("\x00", 8) + "\x01",
			dump:  decodeError,
		},
		{
			name:  "a uint128 of 17 bytes",
			field: "\x11\x03" + strings.Repeat("\x00", 16) + "\x01",
			dump:  decodeError,
		},
		{name: "a double of 4 bytes", field: "\x64\x3f\xc0\x00\x00", dump: decodeError},
		{
			name:  "a float of 8 bytes",
			field: "\x08\x08\x3f\xf8\x00\x00\x00\x00\x00\x00",
			dump:  decodeError,
		},
		{name: "a float of 3 bytes", field: "\x03\x08\x3f\xc0\x00", dump: decodeError},
		{name: "a pointer to a pointer", field: "\x20\x0c", dump: decodeError},
		{
			name:  "a pointer to an offset after the data section",
			field: "\x38\xff\xff\xff\xf0",
			dump:  decodeError,
		},
		{
			name:  "a map whose key is a uint16",
			field: "\xe1" + "\xa1\x01" + "\xa1\x02",
			dump:  decodeError,
		},
		{
			name:  "a map whose key is a bytes value",
			field: "\xe1" + "\x81a" + "\xa1\x02",
			dump:  decodeError,
		},
		{
			name:  "a map whose key is a pointer to a uint16",
			field: "\xe1" + "\x20\x0a" + "\xa1\x01",
			dump:  decodeError,
		},
		{
			name:  "a map whose key is a pointer to a bytes value",
			field: "\xe1" + "\x20\x0e" + "\xa1\x01",
			dump:  decodeError,
		},
		{
			name:  "a string that is longer than the data section",
			field: "\x5f\xff\xff\xff",
			dump:  decodeError,
		},
		{
			name:  "a map with more pairs than the data section has bytes",
			field: "\xff\xff\xff\xff",
			dump:  decodeError,
		},
	}
}

// decodeOffsetCases returns the cases that depend on an offset in the data
// section.
func decodeOffsetCases() []decodeCase {
	return []decodeCase{
		{name: "a pointer of 2 bytes with the largest value, 2047", field: "\x27\xff", dump: "m{}"},
		{
			name:  "a pointer of 3 bytes with the smallest value, 2048",
			field: "\x28\x00\x00",
			dump:  "u16:9",
		},
		{
			// A value must be finite. The map has a pointer to itself.
			name: "a map whose value is a pointer to that map",
			fieldAt: func(offset int) string {
				return "\xe1" + "\x41a" + threeBytePointer(offset)
			},
			dump: decodeError,
		},
	}
}

func decodeLongStringCases() []decodeCase {
	return []decodeCase{
		{
			name:  "a string of 65,820 bytes, the largest size with two size bytes",
			field: "\x5e\xff\xff" + strings.Repeat("a", 65820),
			dump:  "s:" + strings.Repeat("61", 65820),
		},
		{
			name:  "a string of 65,821 bytes, the smallest size with three size bytes",
			field: "\x5f\x00\x00\x00" + strings.Repeat("a", 65821),
			dump:  "s:" + strings.Repeat("61", 65821),
		},
	}
}

// threeBytePointer returns a pointer of three bytes to the offset.
func threeBytePointer(offset int) string {
	value := offset - 2048
	if value < 0 || value >= 1<<19 {
		panic(fmt.Sprintf("the offset %d does not fit a pointer of three bytes", offset))
	}
	return string([]byte{0x28 | byte(value>>16), byte((value >> 8) & 0xff), byte(value & 0xff)})
}
