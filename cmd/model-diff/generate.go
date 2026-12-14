package main

import (
	"bytes"
	"encoding/hex"
	"fmt"
	"math"
	"math/rand/v2"
	"net/netip"
	"os"
	"slices"
	"strconv"
	"strings"

	"github.com/maxmind/mmdbwriter/v2"
	"github.com/maxmind/mmdbwriter/v2/mmdbtype"
)

// The lengths of the generated strings and bytes values. They are around the
// limits of the size encodings.
var generatedLengths = []int{0, 1, 2, 27, 28, 29, 30, 284, 285, 286, 300}

// generateDatabase writes a database with mmdbwriter from random data. It
// returns the database, and for each network a lookup command and the output
// line that the model must print for it, with a "*" for the data offset.
func generateDatabase(rng *rand.Rand) ([]byte, map[string]string, error) {
	ipVersion := []int{4, 6}[rng.IntN(2)]
	bits := 32
	if ipVersion == 6 {
		bits = 128
	}

	tree, err := mmdbwriter.New(mmdbwriter.Options{
		BuildEpoch:              1_000_000_000,
		DatabaseType:            "Generated",
		Description:             map[string]string{"en": "A generated database"},
		DisableIPv4Aliasing:     true,
		IncludeReservedNetworks: true,
		IPVersion:               ipVersion,
		Languages:               []string{"en"},
		RecordSize:              []int{24, 28, 32}[rng.IntN(3)],
	})
	if err != nil {
		return nil, nil, fmt.Errorf("creating the writer: %w", err)
	}

	// mmdbwriter stores equal values one time and writes pointers to them. A
	// pool of values that the networks share makes pointers frequent.
	pool := make([]mmdbtype.DataType, 4)
	for i := range pool {
		pool[i] = randomValue(rng, pool[:i], 1)
	}

	expected := map[string]string{}
	for i, prefix := range randomPrefixes(rng, bits, 1+rng.IntN(12)) {
		// The identifier makes each value different, so that mmdbwriter
		// does not merge two networks into one.
		value := mmdbtype.Map{
			"id":    mmdbtype.Uint32(i),
			"value": randomValue(rng, pool, 0),
		}
		if err := tree.Insert(prefix, value); err != nil {
			return nil, nil, fmt.Errorf("inserting %s: %w", prefix, err)
		}
		address := randomAddress(rng, prefix).String()
		expected["L "+address] = fmt.Sprintf(
			"L %s found %d * ok %s", address, prefix.Bits(), dumpDataType(value),
		)
	}

	var buf bytes.Buffer
	if _, err := tree.WriteTo(&buf); err != nil {
		return nil, nil, fmt.Errorf("writing the database: %w", err)
	}
	return buf.Bytes(), expected, nil
}

// randomPrefixes returns networks that do not overlap.
func randomPrefixes(rng *rand.Rand, bits, count int) []netip.Prefix {
	var zero netip.Addr
	if bits == 32 {
		zero = netip.AddrFrom4([4]byte{})
	} else {
		zero = netip.AddrFrom16([16]byte{})
	}

	var prefixes []netip.Prefix
	todo := []netip.Prefix{netip.PrefixFrom(zero, 0)}
	for len(todo) > 0 && len(prefixes) < count {
		i := rng.IntN(len(todo))
		prefix := todo[i]
		todo = append(todo[:i], todo[i+1:]...)

		if prefix.Bits() >= 1 && (prefix.Bits() == bits || rng.IntN(100) < 35) {
			if rng.IntN(100) < 80 {
				prefixes = append(prefixes, prefix)
			}
			continue
		}

		// The two halves of the network.
		address := prefix.Addr().AsSlice()
		low, _ := netip.AddrFromSlice(address)
		address[prefix.Bits()/8] |= 1 << (7 - prefix.Bits()%8)
		high, _ := netip.AddrFromSlice(address)
		todo = append(todo,
			netip.PrefixFrom(low, prefix.Bits()+1),
			netip.PrefixFrom(high, prefix.Bits()+1))
	}
	return prefixes
}

func randomValue(rng *rand.Rand, pool []mmdbtype.DataType, depth int) mmdbtype.DataType {
	if len(pool) > 0 && rng.IntN(100) < 25 {
		return pool[rng.IntN(len(pool))]
	}

	kinds := 10
	if depth < 4 {
		kinds = 14
	}
	switch rng.IntN(kinds) {
	case 0:
		return mmdbtype.String(randomText(rng))
	case 1:
		value := make([]byte, generatedLengths[rng.IntN(len(generatedLengths))])
		for i := range value {
			//nolint:gosec // a random byte.
			value[i] = byte(rng.IntN(256))
		}
		return mmdbtype.Bytes(value)
	case 2:
		return mmdbtype.Float64(math.Float64frombits(finiteBits(rng.Uint64(), 0x7ff<<52)))
	case 3:
		//nolint:gosec // the mask keeps the value in 32 bits.
		bits := uint32(finiteBits(uint64(rng.Uint32()), 0xff<<23))
		return mmdbtype.Float32(math.Float32frombits(bits))
	case 4:
		return mmdbtype.Bool(rng.IntN(2) == 1)
	case 5:
		return mmdbtype.Int32(
			[]int32{0, 1, -1, 255, 256, -256, math.MaxInt32, math.MinInt32, rng.Int32()}[rng.IntN(9)],
		)
	case 6:
		//nolint:gosec // the shift keeps the value in 16 bits.
		return mmdbtype.Uint16(rng.Uint32() >> (16 + rng.IntN(16)))
	case 7:
		return mmdbtype.Uint32(rng.Uint32() >> rng.IntN(32))
	case 8:
		return mmdbtype.Uint64(rng.Uint64() >> rng.IntN(64))
	case 9:
		high := rng.Uint64() >> rng.IntN(64)
		if rng.IntN(2) == 0 {
			high = 0
		}
		return mmdbtype.Uint128{High: high, Low: rng.Uint64() >> rng.IntN(64)}
	case 10, 11:
		value := mmdbtype.Slice{}
		for range containerSize(rng, depth) {
			value = append(value, randomValue(rng, pool, depth+1))
		}
		return value
	default:
		value := mmdbtype.Map{}
		suffixes := []string{"", "é", "_long_key_name_to_cross_29_bytes"}
		for i := range containerSize(rng, depth) {
			key := "k" + strconv.Itoa(i) + suffixes[rng.IntN(len(suffixes))]
			value[mmdbtype.String(key)] = randomValue(rng, pool, depth+1)
		}
		return value
	}
}

func containerSize(rng *rand.Rand, depth int) int {
	if depth < 2 {
		return []int{0, 1, 2, 3, 5, 28, 29, 30}[rng.IntN(8)]
	}
	return rng.IntN(4)
}

func randomText(rng *rand.Rand) string {
	alphabet := []rune("abcXYZ09 é漢😀")
	var text strings.Builder
	for range generatedLengths[rng.IntN(len(generatedLengths))] {
		text.WriteRune(alphabet[rng.IntN(len(alphabet))])
	}
	return text.String()
}

// finiteBits clears the lowest bit of the exponent if all exponent bits are
// set, so that the number is not an infinity or a NaN. Readers can change the
// bits of a NaN.
func finiteBits(bits, exponent uint64) uint64 {
	if bits&exponent == exponent {
		bits &^= exponent & -exponent
	}
	return bits
}

// dumpDataType returns the canonical text of a value. mmdbwriter writes the
// keys of a map in sorted order.
func dumpDataType(value mmdbtype.DataType) string {
	switch v := value.(type) {
	case mmdbtype.Map:
		keys := make([]string, 0, len(v))
		for key := range v {
			keys = append(keys, string(key))
		}
		slices.Sort(keys)
		parts := make([]string, 0, len(keys))
		for _, key := range keys {
			parts = append(parts,
				"s:"+hex.EncodeToString([]byte(key))+"="+dumpDataType(v[mmdbtype.String(key)]))
		}
		return "m{" + strings.Join(parts, ",") + "}"
	case mmdbtype.Slice:
		parts := make([]string, 0, len(v))
		for _, element := range v {
			parts = append(parts, dumpDataType(element))
		}
		return "a[" + strings.Join(parts, ",") + "]"
	case mmdbtype.String:
		return "s:" + hex.EncodeToString([]byte(v))
	case mmdbtype.Bytes:
		return "y:" + hex.EncodeToString(v)
	case mmdbtype.Float64:
		return fmt.Sprintf("d:%016x", math.Float64bits(float64(v)))
	case mmdbtype.Float32:
		return fmt.Sprintf("f:%08x", math.Float32bits(float32(v)))
	case mmdbtype.Bool:
		if v {
			return "b:1"
		}
		return "b:0"
	case mmdbtype.Int32:
		return fmt.Sprintf("i32:%d", int32(v))
	case mmdbtype.Uint16:
		return fmt.Sprintf("u16:%d", uint16(v))
	case mmdbtype.Uint32:
		return fmt.Sprintf("u32:%d", uint32(v))
	case mmdbtype.Uint64:
		return fmt.Sprintf("u64:%d", uint64(v))
	case mmdbtype.Uint128:
		return fmt.Sprintf("u128:%016x%016x", v.High, v.Low)
	default:
		panic(fmt.Sprintf("no canonical text for %T", value))
	}
}

func writeFile(path string, data []byte) error {
	//nolint:gosec // the path is in the temporary directory of this tool.
	if err := os.WriteFile(path, data, 0o600); err != nil {
		return fmt.Errorf("writing a database: %w", err)
	}
	return nil
}
