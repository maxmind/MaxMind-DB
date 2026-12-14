package writer

import (
	"bufio"
	"bytes"
	"encoding/json"
	"net/netip"
	"os"
	"path/filepath"
	"testing"

	"github.com/oschwald/maxminddb-golang/v2"
)

func TestConformanceLookupFilesMatchCommitted(t *testing.T) {
	for name, got := range conformanceLookupFiles() {
		want, err := os.ReadFile(conformanceLookupPath(name))
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(got, want) {
			t.Errorf("%s differs from the committed file; regenerate with write-test-data", name)
		}
	}
}

// TestConformanceLookupVectorsWithReader runs the committed vectors with
// maxminddb-golang. It is an example of the adapter that a reader needs.
func TestConformanceLookupVectorsWithReader(t *testing.T) {
	vectors := readLookupVectors(t)
	if len(vectors) == 0 {
		t.Fatal("no vectors")
	}

	readers := map[string]*maxminddb.Reader{}
	for _, vector := range vectors {
		reader, ok := readers[vector.Database]
		if !ok {
			var err error
			reader, err = maxminddb.Open(conformanceLookupPath(vector.Database))
			if err != nil {
				t.Fatalf("opening %s: %v", vector.Database, err)
			}
			t.Cleanup(func() { reader.Close() })
			readers[vector.Database] = reader
		}

		t.Run(vector.Database+"/"+vector.Address, func(t *testing.T) {
			checkLookupVector(t, reader, vector)
		})
	}
}

func checkLookupVector(t *testing.T, reader *maxminddb.Reader, vector LookupVector) {
	t.Helper()

	result := reader.Lookup(netip.MustParseAddr(vector.Address))

	if vector.Result == lookupResultError {
		if result.Err() == nil {
			t.Errorf("got no error, found = %v, prefix = %s", result.Found(), result.Prefix())
		}
		return
	}
	if err := result.Err(); err != nil {
		t.Fatalf("got the error %v", err)
	}

	if got, want := result.Found(), vector.Result == lookupResultData; got != want {
		t.Errorf("got found = %v, want %v", got, want)
	}
	if got := lookupDepth(reader, result.Prefix()); got != *vector.Depth {
		t.Errorf("got depth %d, want %d", got, *vector.Depth)
	}
	if vector.Result == lookupResultData {
		if got := result.Offset(); got != uintptr(*vector.Offset) {
			t.Errorf("got offset %d, want %d", got, *vector.Offset)
		}
	}
}

// lookupDepth returns the number of records that the search read. The reader
// reports an IPv4 prefix for an IPv4 address when the search used the 96 zero
// bits of an IPv6 tree, so those bits are added again.
func lookupDepth(reader *maxminddb.Reader, prefix netip.Prefix) int {
	if reader.Metadata.IPVersion == 6 && prefix.Addr().Is4() {
		return prefix.Bits() + 96
	}
	return prefix.Bits()
}

func readLookupVectors(t *testing.T) []LookupVector {
	t.Helper()

	file, err := os.Open(conformanceLookupPath(ConformanceVectorsFile))
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()

	var vectors []LookupVector
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		var vector LookupVector
		if err := json.Unmarshal(scanner.Bytes(), &vector); err != nil {
			t.Fatal(err)
		}
		vectors = append(vectors, vector)
	}
	if err := scanner.Err(); err != nil {
		t.Fatal(err)
	}
	return vectors
}

func conformanceLookupPath(name string) string {
	return filepath.Join("..", "..", "conformance", ConformanceLookupDir, name)
}
