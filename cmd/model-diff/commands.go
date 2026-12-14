package main

import (
	"bytes"
	"encoding/hex"
	"math/rand/v2"
	"net/netip"
	"strconv"
	"strings"

	"github.com/oschwald/maxminddb-golang/v2"
)

const (
	metadataMarker = "\xab\xcd\xefMaxMind.com"
	// The number of data records of a database that get commands.
	maxEntries = 30
	// The number of networks that the search for data records reads.
	maxNetworks = 5000
	maxPaths    = 12
)

var fixedAddresses = []string{
	"1.1.1.1", "255.255.255.255", "0.0.0.0", "::", "::1", "2001:db8::1",
	"ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff", "::ffff:1.2.3.4",
}

// commandsFor returns lookup commands and path commands for a database. It
// takes the addresses from the networks of the search tree, which the Go
// reader lists, and the paths from the values that the model decodes.
func commandsFor(cfg config, raw []byte) []string {
	var commands []string
	for _, address := range fixedAddresses {
		commands = append(commands, "L "+address)
	}

	reader, err := maxminddb.OpenBytes(raw)
	if err != nil {
		return commands
	}
	defer reader.Close()

	seen := map[uintptr]bool{}
	var lookups []string
	networks := 0
	for result := range reader.Networks() {
		networks++
		if result.Err() != nil || networks > maxNetworks || len(lookups) >= maxEntries {
			break
		}
		if seen[result.Offset()] {
			continue
		}
		seen[result.Offset()] = true
		lookups = append(lookups, "L "+result.Prefix().Addr().String())
	}
	commands = append(commands, lookups...)

	// The model decodes each entry inside its limits. The paths come from
	// its output, so that a database that is costly to decode is not a
	// problem here.
	path := cfg.tempDir + "/commands.mmdb"
	if err := writeFile(path, raw); err != nil {
		return commands
	}
	modelArgs := append(append([]string{"run"}, cfg.modelArgs...), path)
	lines, err := runProgram(cfg, cfg.model, modelArgs, []byte(strings.Join(lookups, "\n")+"\n"))
	if err != nil {
		return commands
	}
	for _, line := range lines {
		fields := strings.Fields(line)
		if len(fields) != 7 || fields[0] != "L" || fields[2] != "found" || fields[5] != "ok" {
			continue
		}
		value, rest := parseDump(fields[6])
		if value == nil || rest != "" {
			continue
		}
		for _, elements := range pathsFor(value) {
			commands = append(commands, "P "+fields[1]+" "+strings.Join(elements, " "))
		}
	}
	return commands
}

// A dumpValue is a value of the canonical text: a map, an array, or a scalar.
type dumpValue struct {
	keys     []string // the keys of a map, in hexadecimal
	children []*dumpValue
	isMap    bool
	isArray  bool
}

// parseDump reads one value from the canonical text and returns the text after
// it. It returns nil for text that it cannot read.
func parseDump(text string) (*dumpValue, string) {
	switch {
	case strings.HasPrefix(text, "m{"):
		value := &dumpValue{isMap: true}
		text = text[2:]
		for !strings.HasPrefix(text, "}") {
			key, rest, found := strings.Cut(text, "=")
			if !found || !strings.HasPrefix(key, "s:") {
				return nil, ""
			}
			child, rest := parseDump(rest)
			if child == nil {
				return nil, ""
			}
			value.keys = append(value.keys, key[2:])
			value.children = append(value.children, child)
			text = strings.TrimPrefix(rest, ",")
		}
		return value, text[1:]
	case strings.HasPrefix(text, "a["):
		value := &dumpValue{isArray: true}
		text = text[2:]
		for !strings.HasPrefix(text, "]") {
			child, rest := parseDump(text)
			if child == nil {
				return nil, ""
			}
			value.children = append(value.children, child)
			text = strings.TrimPrefix(rest, ",")
		}
		return value, text[1:]
	default:
		end := strings.IndexAny(text, ",}]")
		if end < 0 {
			end = len(text)
		}
		if end == 0 {
			return nil, ""
		}
		return &dumpValue{}, text[end:]
	}
}

// pathsFor returns lookup paths for a value: paths that select a value, and
// paths that do not match. Each element is in hexadecimal.
func pathsFor(value *dumpValue) [][]string {
	var paths [][]string
	noSuchKey := hex.EncodeToString([]byte("no_such_key"))

	var walk func(v *dumpValue, prefix []string, depth int)
	walk = func(v *dumpValue, prefix []string, depth int) {
		if len(paths) >= maxPaths || depth > 3 {
			return
		}
		with := func(element string) []string {
			return append(append([]string{}, prefix...), element)
		}
		switch {
		case v.isMap:
			for i, key := range v.keys {
				// An adapter gets a key as a C string and as one word.
				if i >= 6 || key == "" || strings.Contains(key, "00") && hasNUL(key) {
					continue
				}
				paths = append(paths, with(key))
				walk(v.children[i], with(key), depth+1)
			}
			paths = append(paths, with(noSuchKey))
		case v.isArray:
			count := len(v.children)
			for _, index := range []int{0, count - 1, -1, count} {
				paths = append(paths, with(hex.EncodeToString([]byte(strconv.Itoa(index)))))
			}
			if count > 0 {
				last := hex.EncodeToString([]byte(strconv.Itoa(count - 1)))
				walk(v.children[count-1], with(last), depth+1)
			}
		default:
			paths = append(paths, with(hex.EncodeToString([]byte("x"))))
		}
	}
	walk(value, nil, 0)

	if len(paths) > maxPaths+4 {
		paths = paths[:maxPaths+4]
	}
	return paths
}

func hasNUL(hexKey string) bool {
	key, err := hex.DecodeString(hexKey)
	return err != nil || bytes.IndexByte(key, 0) >= 0
}

type region struct{ start, end int }

// mutationRegions returns the byte ranges that a mutation selects from: the
// search tree, the data section and the metadata, and the whole file.
func mutationRegions(raw []byte) []region {
	whole := region{0, len(raw)}
	reader, err := maxminddb.OpenBytes(raw)
	marker := bytes.LastIndex(raw, []byte(metadataMarker))
	if err != nil || marker < 0 {
		return []region{whole}
	}
	defer reader.Close()

	treeSize := int(reader.Metadata.NodeCount * reader.Metadata.RecordSize / 4)
	dataStart := treeSize + 16
	if dataStart > marker {
		return []region{whole}
	}
	tree := region{0, treeSize}
	data := region{dataStart, marker}
	metadata := region{marker, len(raw)}
	return []region{tree, data, data, data, metadata, metadata, whole}
}

// mutate changes one to three bytes of raw. It returns the mutant and a note
// that says what it changed.
func mutate(rng *rand.Rand, raw []byte, regions []region) ([]byte, string) {
	mutant := bytes.Clone(raw)
	interesting := []byte{0, 1, 0x1f, 0x20, 0x3f, 0x5d, 0x5e, 0x5f, 0x7f, 0x80, 0xe0, 0xff}
	var notes []string
	for range []int{1, 1, 1, 2, 3}[rng.IntN(5)] {
		r := regions[rng.IntN(len(regions))]
		if r.end <= r.start {
			r = region{0, len(mutant)}
		}
		pos := r.start + rng.IntN(r.end-r.start)
		old := mutant[pos]
		switch rng.IntN(4) {
		case 0:
			mutant[pos] ^= 1 << rng.IntN(8)
		case 1:
			mutant[pos] = interesting[rng.IntN(len(interesting))]
		case 2:
			//nolint:gosec // a random byte.
			mutant[pos] = byte(rng.IntN(256))
		default:
			mutant[pos] += []byte{1, 0xff}[rng.IntN(2)]
		}
		notes = append(notes, strconv.Itoa(pos)+":"+hex.EncodeToString([]byte{old})+
			"->"+hex.EncodeToString([]byte{mutant[pos]}))
	}
	return mutant, strings.Join(notes, ",")
}

// randomAddress returns an address in prefix.
func randomAddress(rng *rand.Rand, prefix netip.Prefix) netip.Addr {
	address := prefix.Addr().AsSlice()
	for bit := prefix.Bits(); bit < len(address)*8; bit++ {
		if rng.IntN(2) == 1 {
			address[bit/8] |= 1 << (7 - bit%8)
		}
	}
	result, _ := netip.AddrFromSlice(address)
	return result
}
