package writer

import (
	"bytes"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/oschwald/maxminddb-golang/v2"
	"github.com/oschwald/maxminddb-golang/v2/mmdbdata"
)

// TestFixedEpochFixturesMatchCommitted checks the mmdbwriter-generated
// databases that have a fixed build epoch. The other test-data databases record
// the build time. TestRawBadDataFixturesMatchCommitted checks the raw bad-data
// databases.
func TestFixedEpochFixturesMatchCommitted(t *testing.T) {
	dir := t.TempDir()
	w, err := New(filepath.Join("..", "..", "source-data"), dir)
	if err != nil {
		t.Fatal(err)
	}
	if err := w.WriteGeoIP2TestDB(); err != nil {
		t.Fatal(err)
	}
	if err := w.WriteBadDataDBs(dir); err != nil {
		t.Fatal(err)
	}

	for name, committed := range map[string]string{
		"GeoIP-Residential-Proxy-Test.mmdb":    "test-data",
		"libmaxminddb-deep-nesting.mmdb":       "bad-data/libmaxminddb",
		"libmaxminddb-deep-array-nesting.mmdb": "bad-data/libmaxminddb",
	} {
		//nolint:gosec // name comes from the fixed cases map, not user input.
		got, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			t.Fatal(err)
		}
		//nolint:gosec // name comes from the fixed cases map, not user input.
		want, err := os.ReadFile(filepath.Join("..", "..", committed, name))
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(got, want) {
			t.Errorf("%s differs from the committed file; regenerate with write-test-data", name)
		}
	}
}

func TestRawBadDataFixturesMatchCommitted(t *testing.T) {
	for name, got := range rawBadDataFixtures() {
		//nolint:gosec // name comes from the fixed fixtures map, not user input.
		want, err := os.ReadFile(filepath.Join("..", "..", "bad-data", "libmaxminddb", name))
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(got, want) {
			t.Errorf("%s differs from the committed file; regenerate with write-test-data", name)
		}
	}
}

// TestRepeatedKeyFixturesRepeatKeys checks that each repeated-key fixture
// still repeats its key. The byte-equality test passes after a regeneration
// that drops the repeat, so it cannot catch that.
func TestRepeatedKeyFixturesRepeatKeys(t *testing.T) {
	tests := []struct {
		name        string
		description bool
		key         string
	}{
		{"libmaxminddb-repeated-metadata-key.mmdb", false, "database_type"},
		{"libmaxminddb-repeated-node-count.mmdb", false, "node_count"},
		{"libmaxminddb-repeated-pointer-key.mmdb", false, "database_type"},
		{"libmaxminddb-repeated-description-key.mmdb", true, "en"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			data, err := os.ReadFile(
				filepath.Join("..", "..", "bad-data", "libmaxminddb", test.name),
			)
			if err != nil {
				t.Fatal(err)
			}
			_, metadata, found := bytes.CutLast(data, []byte(metadataMarker))
			if !found {
				t.Fatal("no metadata marker")
			}

			counts := countMapKeys(t, mmdbdata.NewDecoder(metadata, 0), test.description)
			if counts[test.key] != 2 {
				t.Errorf("key %q appears %d times, want 2", test.key, counts[test.key])
			}
		})
	}
}

// countMapKeys counts the keys of the top-level metadata map, or of its
// description map if description is true.
func countMapKeys(t *testing.T, decoder *mmdbdata.Decoder, description bool) map[string]int {
	t.Helper()
	keys, _, err := decoder.ReadMap()
	if err != nil {
		t.Fatal(err)
	}
	counts := map[string]int{}
	for key, err := range keys {
		if err != nil {
			t.Fatal(err)
		}
		if description && string(key) == "description" {
			return countMapKeys(t, decoder, false)
		}
		counts[string(key)]++
	}
	if description {
		t.Fatal("no description key")
	}
	return counts
}

// TestDataSectionFixtureSizes checks the size of the data section in the
// databases that test where the data section ends. The size is the number of
// bytes between the 16-byte separator after the 1-node search tree and the
// last metadata marker. A negative size means that the search tree or the
// separator does not fit before the marker.
func TestDataSectionFixtureSizes(t *testing.T) {
	const searchTreeSize = 6
	tests := map[string]int{
		"libmaxminddb-data-section-empty.mmdb":                0,
		"libmaxminddb-data-section-1-byte.mmdb":               1,
		"libmaxminddb-data-section-2-bytes.mmdb":              2,
		"libmaxminddb-data-section-truncated-size.mmdb":       2,
		"libmaxminddb-data-ends-at-metadata-marker.mmdb":      3,
		"libmaxminddb-data-extends-into-metadata-marker.mmdb": 3,
		"libmaxminddb-data-contains-metadata-marker.mmdb":     15,
		"libmaxminddb-pointer-into-metadata.mmdb":             3,
		"libmaxminddb-record-points-at-metadata-marker.mmdb":  3,
		"libmaxminddb-boolean-size-2.mmdb":                    2,
		"libmaxminddb-no-data-separator.mmdb":                 -16,
		"libmaxminddb-short-data-separator.mmdb":              -8,
		"libmaxminddb-no-search-tree.mmdb":                    -22,
		"libmaxminddb-metadata-truncated-size.mmdb":           -22,
	}
	for name, want := range tests {
		//nolint:gosec // name comes from the fixed cases map, not user input.
		data, err := os.ReadFile(filepath.Join("..", "..", "bad-data", "libmaxminddb", name))
		if err != nil {
			t.Fatal(err)
		}
		marker := bytes.LastIndex(data, []byte(metadataMarker))
		if marker < 0 {
			t.Fatalf("%s: no metadata marker", name)
		}
		if got := marker - searchTreeSize - dataSeparatorSize; got != want {
			t.Errorf("%s: data section size = %d, want %d", name, got, want)
		}
	}
}

// TestPointersToScalarsFixture checks the value of each record and that each
// value in the map is a pointer. The byte-equality test passes after a
// regeneration that writes the values inline, so it cannot catch that.
func TestPointersToScalarsFixture(t *testing.T) {
	path := filepath.Join(
		"..", "..", "bad-data", "libmaxminddb", "libmaxminddb-pointers-to-scalars.mmdb",
	)
	reader, err := maxminddb.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	for ip, want := range map[string]any{
		"0.0.0.0": map[string]any{
			"boolean": false,
			"uint16":  uint64(0),
			"array":   []any{uint64(0)},
		},
		"128.0.0.0": false,
		"192.0.0.0": uint64(0),
	} {
		var got any
		if err := reader.Lookup(netip.MustParseAddr(ip)).Decode(&got); err != nil {
			t.Errorf("%s: %v", ip, err)
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%s: got %#v, want %#v", ip, got, want)
		}
	}
	// Found also returns false when the lookup fails.
	noRecord := reader.Lookup(netip.MustParseAddr("64.0.0.0"))
	if err := noRecord.Err(); err != nil {
		t.Errorf("64.0.0.0: %v", err)
	}
	if noRecord.Found() {
		t.Error("64.0.0.0 has a record")
	}
	if err := reader.Close(); err != nil {
		t.Fatal(err)
	}

	data, err := os.ReadFile(filepath.Clean(path))
	if err != nil {
		t.Fatal(err)
	}

	// The data section starts with the map. Each value in it, and the array
	// element, must be a pointer and not the value itself.
	const (
		nodeCount      = 3
		searchTreeSize = nodeCount * 6
		firstRecord    = nodeCount + dataSeparatorSize
		booleanPointer = "\x21\x00"
		uint16Pointer  = "\x21\x02"
		booleanKey     = "\xe3\x47boolean"
		uint16Key      = "\x46uint16"
	)
	wantMap := booleanKey + booleanPointer +
		uint16Key + uint16Pointer +
		"\x45array\x01\x04" + uint16Pointer
	dataStart := searchTreeSize + dataSeparatorSize
	// The boolean target has a size of 0, and so does the uint16 target, which
	// is the last byte of the data section.
	wantTargets := "\x00\x07\xa0" + metadataMarker
	if len(data) < dataStart+pointerTargetBooleanOffset+len(wantTargets) {
		t.Fatalf("the file has %d bytes, which is too short", len(data))
	}
	if got := data[dataStart : dataStart+len(wantMap)]; string(got) != wantMap {
		t.Errorf("the data section starts with %x, want %x", got, wantMap)
	}

	targets := data[dataStart+pointerTargetBooleanOffset:]
	if !strings.HasPrefix(string(targets), wantTargets) {
		t.Errorf("the pointer targets are %x, want %x", targets[:3], wantTargets[:3])
	}

	// The records of the third node must point at the two pointers in the map.
	booleanRecord := firstRecord + len(booleanKey)
	uint16Record := booleanRecord + len(booleanPointer) + len(uint16Key)
	wantNode := []byte{0, 0, byte(booleanRecord), 0, 0, byte(uint16Record)}
	if got := data[searchTreeSize-6 : searchTreeSize]; !bytes.Equal(got, wantNode) {
		t.Errorf("the third node is %x, want %x", got, wantNode)
	}
}

// TestBadRecordFixturesHaveBadRecords checks that the data record of each
// fixture still has its bad value or bad key, and what follows it. The
// byte-equality test passes after a regeneration that drops either one, so it
// cannot catch that.
func TestBadRecordFixturesHaveBadRecords(t *testing.T) {
	// The record follows the 1-node search tree and the separator.
	const dataStart = 6 + dataSeparatorSize
	for name, wantRecord := range map[string]string{
		"libmaxminddb-extended-type-0.mmdb": "\xe2\x42ip\x00\x00\x45after\x44test",
		"libmaxminddb-extended-type-9.mmdb": "\xe2\x42ip\x00\x09\x45after\x44test",
		"libmaxminddb-container-type.mmdb":  "\xe2\x42ip\x00\x05\x45after\x44test",
		"libmaxminddb-end-marker-type.mmdb": "\xe2\x42ip\x00\x06\x45after\x44test",
		// The key is the uint16 1.
		"libmaxminddb-non-string-map-key.mmdb": "\xe1\xa2\x00\x01\x44test",
		// The key is the bytes value "ip".
		"libmaxminddb-non-string-bytes-map-key.mmdb": "\xe1\x82ip\x44test",
		"libmaxminddb-non-string-nested-map-key.mmdb": "\xe2\x43map" +
			"\xe1\xa2\x00\x01\x44test" + "\x45after\x44test",
		// The key is a pointer to the uint16 1 after the map.
		"libmaxminddb-non-string-pointer-map-key.mmdb": "\xe1\x20\x08\x44test" +
			"\xa2\x00\x01",
	} {
		t.Run(name, func(t *testing.T) {
			path := filepath.Join("..", "..", "bad-data", "libmaxminddb", name)
			data, err := os.ReadFile(filepath.Clean(path))
			if err != nil {
				t.Fatal(err)
			}
			if len(data) < dataStart+len(wantRecord) {
				t.Fatalf("the file has %d bytes, which is too short", len(data))
			}
			if got := data[dataStart : dataStart+len(wantRecord)]; string(got) != wantRecord {
				t.Errorf("the record is %x, want %x", got, wantRecord)
			}

			reader, err := maxminddb.Open(path)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() {
				if err := reader.Close(); err != nil {
					t.Error(err)
				}
			})

			// The two addresses use the left record and the right record.
			for _, ip := range []string{"1.1.1.1", "200.1.1.1"} {
				result := reader.Lookup(netip.MustParseAddr(ip))
				if err := result.Err(); err != nil {
					t.Errorf("%s: %v", ip, err)
				}
				if !result.Found() {
					t.Errorf("%s has no record", ip)
				}
				var record any
				if err := result.Decode(&record); err == nil {
					t.Errorf("%s: Decode returned no error", ip)
				}
			}
		})
	}
}

// TestNonStringDescriptionKeyFixture checks that the description map still has
// its uint16 key, and that maxminddb-golang does not open the database.
func TestNonStringDescriptionKeyFixture(t *testing.T) {
	path := filepath.Join(
		"..", "..", "bad-data", "libmaxminddb", "libmaxminddb-non-string-description-key.mmdb",
	)
	data, err := os.ReadFile(filepath.Clean(path))
	if err != nil {
		t.Fatal(err)
	}
	_, metadata, found := bytes.CutLast(data, []byte(metadataMarker))
	if !found {
		t.Fatal("no metadata marker")
	}
	want := []byte("\x4bdescription\xe1\xa2\x00\x01\x44Test")
	if !bytes.Contains(metadata, want) {
		t.Errorf("the metadata has no description map %x", want)
	}

	// The error must be for the key. A database with another fault in its
	// metadata also does not open.
	reader, err := maxminddb.Open(path)
	if err == nil {
		t.Error("Open returned no error")
		if err := reader.Close(); err != nil {
			t.Error(err)
		}
	} else if !strings.Contains(err.Error(), "map key type") {
		t.Errorf("Open error = %v, want an error for the map key type", err)
	}
}

// TestMajorVersion3FixtureHasMajorVersion3 checks that the metadata still has
// the "new" key with a value of extended type byte 9, and the major version 3
// after it. The byte-equality test passes after a regeneration that drops
// either one, so it cannot catch that. The test reads the bytes, because a
// reader that checks the major version does not open this database.
func TestMajorVersion3FixtureHasMajorVersion3(t *testing.T) {
	data, err := os.ReadFile(
		filepath.Join("..", "..", "bad-data", "libmaxminddb", "libmaxminddb-major-version-3.mmdb"),
	)
	if err != nil {
		t.Fatal(err)
	}
	_, metadata, found := bytes.CutLast(data, []byte(metadataMarker))
	if !found {
		t.Fatal("no metadata marker")
	}

	_, afterNew, found := bytes.Cut(metadata, []byte("\x43new\x00\x09"))
	if !found {
		t.Fatal(`no "new" key with a value of extended type byte 9`)
	}
	version := []byte("\x5bbinary_format_major_version\xa2\x00\x03")
	if !bytes.Contains(afterNew, version) {
		t.Error(`no major version 3 after the "new" key`)
	}
}

// TestOptionalMetadataFixtures checks that each fixture for an optional
// metadata key does not have that key, and that the zero-epoch fixture has a
// build_epoch of 0. The byte-equality test passes after a regeneration that
// puts the key back, so it cannot catch that.
func TestOptionalMetadataFixtures(t *testing.T) {
	languages := []byte("\x49languages")
	description := []byte("\x4bdescription")
	zeroEpoch := []byte("\x4bbuild_epoch\x08\x02\x00\x00\x00\x00\x00\x00\x00\x00")

	tests := []struct {
		name    string
		present [][]byte
		absent  [][]byte
	}{
		{
			name:    "libmaxminddb-metadata-no-languages.mmdb",
			present: [][]byte{description},
			absent:  [][]byte{languages},
		},
		{
			name:    "libmaxminddb-metadata-no-description.mmdb",
			present: [][]byte{languages},
			absent:  [][]byte{description},
		},
		{
			name:    "libmaxminddb-zero-epoch.mmdb",
			present: [][]byte{languages, description, zeroEpoch},
		},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			data, err := os.ReadFile(
				filepath.Join("..", "..", "bad-data", "libmaxminddb", test.name),
			)
			if err != nil {
				t.Fatal(err)
			}
			_, metadata, found := bytes.CutLast(data, []byte(metadataMarker))
			if !found {
				t.Fatal("no metadata marker")
			}
			for _, want := range test.present {
				if !bytes.Contains(metadata, want) {
					t.Errorf("the metadata does not have %q", want)
				}
			}
			for _, unwanted := range test.absent {
				if bytes.Contains(metadata, unwanted) {
					t.Errorf("the metadata has %q", unwanted)
				}
			}
		})
	}
}

func TestDeepNestingFixturesExceedMaxDepth(t *testing.T) {
	for _, name := range []string{
		"libmaxminddb-deep-nesting.mmdb",
		"libmaxminddb-deep-array-nesting.mmdb",
	} {
		reader, err := maxminddb.Open(filepath.Join("..", "..", "bad-data", "libmaxminddb", name))
		if err != nil {
			t.Fatal(err)
		}
		for _, ip := range []string{"1.1.1.1", "200.1.1.1"} {
			var v any
			err := reader.Lookup(netip.MustParseAddr(ip)).Decode(&v)
			if err == nil ||
				!strings.Contains(err.Error(), "exceeded maximum data structure depth") {
				t.Errorf("%s %s: error = %v, want a depth error", name, ip, err)
			}
		}
		if err := reader.Close(); err != nil {
			t.Fatal(err)
		}
	}
}

// TestMetadataPointersFixtureUsesPointers checks that the metadata stores its
// repeated string one time. The metadata uses the string four times, so the
// other uses must be pointers.
func TestMetadataPointersFixtureUsesPointers(t *testing.T) {
	data, err := os.ReadFile(
		filepath.Join("..", "..", "test-data", "MaxMind-DB-test-metadata-pointers.mmdb"),
	)
	if err != nil {
		t.Fatal(err)
	}
	start := bytes.LastIndex(data, []byte("\xab\xcd\xefMaxMind.com"))
	if start < 0 {
		t.Fatal("metadata marker not found")
	}
	if n := bytes.Count(data[start:], []byte("Lots of pointers in metadata")); n != 1 {
		t.Errorf("metadata has %d copies of the repeated string, want 1", n)
	}
}
