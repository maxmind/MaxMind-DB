package writer

import (
	"bufio"
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/oschwald/maxminddb-golang/v2"
	"github.com/oschwald/maxminddb-golang/v2/mmdbdata"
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

func TestConformanceDecodeFilesMatchCommitted(t *testing.T) {
	for name, got := range conformanceDecodeFiles() {
		want, err := os.ReadFile(conformanceDecodePath(name))
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(got, want) {
			t.Errorf("%s differs from the committed file; regenerate with write-test-data", name)
		}
	}
}

// TestConformanceDecodeVectorsWithReader runs the committed decode vectors
// with maxminddb-golang. It is an example of the adapter that a reader needs.
func TestConformanceDecodeVectorsWithReader(t *testing.T) {
	file, err := os.Open(conformanceDecodePath(ConformanceVectorsFile))
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()

	readers := map[string]*maxminddb.Reader{}
	count := 0
	scanner := bufio.NewScanner(file)
	scanner.Buffer(nil, 1<<20)
	for scanner.Scan() {
		var vector DecodeVector
		if err := json.Unmarshal(scanner.Bytes(), &vector); err != nil {
			t.Fatal(err)
		}
		count++

		reader, ok := readers[vector.Database]
		if !ok {
			reader, err = maxminddb.Open(conformanceDecodePath(vector.Database))
			if err != nil {
				t.Fatalf("opening %s: %v", vector.Database, err)
			}
			t.Cleanup(func() { reader.Close() })
			readers[vector.Database] = reader
		}

		t.Run(vector.Database+"/"+vector.Case, func(t *testing.T) {
			var value canonicalText
			err := reader.Lookup(netip.MustParseAddr(vector.Address)).Decode(&value)
			got := value.text.String()
			if err != nil {
				got = decodeError
			}
			if got != vector.Dump {
				t.Errorf("got %s, want %s (error: %v)", shorten(got), shorten(vector.Dump), err)
			}
		})
	}
	if err := scanner.Err(); err != nil {
		t.Fatal(err)
	}
	if count == 0 {
		t.Fatal("no vectors")
	}
}

// canonicalText decodes a value into its canonical text. See
// conformance/README.md. The reader does not apply its resource limits to a
// type that decodes itself, so this type has the limits on the depth and on
// the number of values.
type canonicalText struct {
	text   strings.Builder
	values int
}

func (c *canonicalText) UnmarshalMaxMindDB(d *mmdbdata.Decoder) error {
	return c.decode(d, 0)
}

func (c *canonicalText) decode(d *mmdbdata.Decoder, depth int) error {
	c.values++
	if depth > 512 || c.values > 65536 {
		return errors.New("the value exceeds the resource limits")
	}

	kind, err := d.PeekKind()
	if err != nil {
		return err
	}

	switch kind {
	case mmdbdata.KindMap:
		pairs, _, err := d.ReadMap()
		if err != nil {
			return err
		}
		c.text.WriteString("m{")
		first := true
		for key, err := range pairs {
			if err != nil {
				return err
			}
			if !first {
				c.text.WriteString(",")
			}
			first = false
			c.values++
			c.text.WriteString("s:" + hex.EncodeToString(key) + "=")
			if err := c.decode(d, depth+1); err != nil {
				return err
			}
		}
		c.text.WriteString("}")
	case mmdbdata.KindSlice:
		values, _, err := d.ReadSlice()
		if err != nil {
			return err
		}
		c.text.WriteString("a[")
		first := true
		for err := range values {
			if err != nil {
				return err
			}
			if !first {
				c.text.WriteString(",")
			}
			first = false
			if err := c.decode(d, depth+1); err != nil {
				return err
			}
		}
		c.text.WriteString("]")
	default:
		return c.decodeScalar(d, kind)
	}
	return nil
}

func (c *canonicalText) decodeScalar(d *mmdbdata.Decoder, kind mmdbdata.Kind) error {
	var err error
	switch kind {
	case mmdbdata.KindString:
		var value string
		value, err = d.ReadString()
		c.text.WriteString("s:" + hex.EncodeToString([]byte(value)))
	case mmdbdata.KindBytes:
		var value []byte
		value, err = d.ReadBytes()
		c.text.WriteString("y:" + hex.EncodeToString(value))
	case mmdbdata.KindFloat64:
		var value float64
		value, err = d.ReadFloat64()
		fmt.Fprintf(&c.text, "d:%016x", math.Float64bits(value))
	case mmdbdata.KindFloat32:
		var value float32
		value, err = d.ReadFloat32()
		fmt.Fprintf(&c.text, "f:%08x", math.Float32bits(value))
	case mmdbdata.KindUint16:
		var value uint16
		value, err = d.ReadUint16()
		fmt.Fprintf(&c.text, "u16:%d", value)
	case mmdbdata.KindUint32:
		var value uint32
		value, err = d.ReadUint32()
		fmt.Fprintf(&c.text, "u32:%d", value)
	case mmdbdata.KindInt32:
		var value int32
		value, err = d.ReadInt32()
		fmt.Fprintf(&c.text, "i32:%d", value)
	case mmdbdata.KindUint64:
		var value uint64
		value, err = d.ReadUint64()
		fmt.Fprintf(&c.text, "u64:%d", value)
	case mmdbdata.KindUint128:
		var high, low uint64
		high, low, err = d.ReadUint128()
		fmt.Fprintf(&c.text, "u128:%016x%016x", high, low)
	case mmdbdata.KindBool:
		var value bool
		value, err = d.ReadBool()
		if value {
			c.text.WriteString("b:1")
		} else {
			c.text.WriteString("b:0")
		}
	default:
		return fmt.Errorf("unexpected kind %v", kind)
	}
	return err
}

func shorten(text string) string {
	if len(text) > 120 {
		return text[:120] + "..."
	}
	return text
}

func conformanceDecodePath(name string) string {
	return filepath.Join("..", "..", "conformance", ConformanceDecodeDir, name)
}
