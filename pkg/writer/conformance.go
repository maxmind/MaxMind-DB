package writer

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
)

// The conformance cases for the search tree lookup. Each database has a small
// search tree that is written record by record, and each vector gives the
// result that a lookup of one address in one database must have. The results
// here are written by hand from the specification. A reader does not compute
// them.

const (
	// ConformanceLookupDir is the directory of the lookup cases in the
	// conformance directory.
	ConformanceLookupDir = "lookup"
	// ConformanceVectorsFile is the name of the file with the vectors.
	ConformanceVectorsFile = "vectors.jsonl"

	// The data section of each conformance database: the strings "a", "b"
	// and "c" at the offsets 0, 2 and 4, and an empty map at the offset 6.
	// The empty map is the last byte, so 6 is the last valid offset.
	conformanceData = "\x41a\x41b\x41c\xe0"

	lookupResultData  = "data"
	lookupResultEmpty = "empty"
	lookupResultError = "error"
)

// LookupVector is one line of the vectors file. Depth is the number of records
// that the search reads, counted from the top node of the tree. It is present
// for the results "data" and "empty". Offset is the offset in the data section.
// It is present for the result "data".
type LookupVector struct {
	Database string `json:"database"`
	Address  string `json:"address"`
	Result   string `json:"result"`
	Depth    *int   `json:"depth,omitempty"`
	Offset   *int   `json:"offset,omitempty"`
}

// lookupDatabase describes the search tree of a conformance database and the
// vectors for it. The same tree is written one time for each record size.
type lookupDatabase struct {
	name        string
	ipVersion   uint16
	recordSizes []uint16
	networks    []lookupNetwork
	vectors     []LookupVector
	// data is the data section. If it is empty, the database has
	// conformanceData.
	data string
}

// lookupNetwork is one network in the tree. Exactly one of record, alias and
// deeper is set. A network that is not listed has a record that is equal to
// the node count.
type lookupNetwork struct {
	prefix string
	// record gives the value of the record for this network.
	record func(nodeCount uint32) uint32
	// alias is a prefix in the same tree. The record for this network is the
	// number of the node below that prefix, so the two share a subtree.
	alias string
	// deeper makes the record the number of one more node. With a prefix of
	// the full address length, the tree is deeper than an address.
	deeper bool
}

type lookupTreeNode struct {
	number   uint32
	children [2]*lookupTreeNode
	records  [2]func(nodeCount uint32) uint32
}

// WriteConformanceDBs writes the conformance databases and the vectors file to
// the lookup directory in target.
func (w *Writer) WriteConformanceDBs(target string) error {
	dir := filepath.Join(target, ConformanceLookupDir)
	//nolint:gosec // not security sensitive.
	if err := os.MkdirAll(dir, os.ModePerm); err != nil {
		return fmt.Errorf("creating conformance directory: %w", err)
	}

	for name, data := range conformanceLookupFiles() {
		if err := writeRawDB(dir, name, data); err != nil {
			return fmt.Errorf("writing %s: %w", name, err)
		}
	}

	dir = filepath.Join(target, ConformanceDecodeDir)
	//nolint:gosec // not security sensitive.
	if err := os.MkdirAll(dir, os.ModePerm); err != nil {
		return fmt.Errorf("creating conformance directory: %w", err)
	}
	for name, data := range conformanceDecodeFiles() {
		if err := writeRawDB(dir, name, data); err != nil {
			return fmt.Errorf("writing %s: %w", name, err)
		}
	}
	return nil
}

// conformanceLookupFiles returns the conformance databases and the vectors
// file, keyed by filename. The writer and the byte-equality test share this
// map.
func conformanceLookupFiles() map[string][]byte {
	files := map[string][]byte{}
	var vectors bytes.Buffer
	encoder := json.NewEncoder(&vectors)

	for _, db := range lookupDatabases() {
		for _, recordSize := range db.recordSizes {
			name := fmt.Sprintf("%s-%d.mmdb", db.name, recordSize)
			files[name] = buildLookupDB(db, recordSize)
			for _, vector := range db.vectors {
				vector.Database = name
				if err := encoder.Encode(vector); err != nil {
					panic(err)
				}
			}
		}
	}

	files[ConformanceVectorsFile] = vectors.Bytes()
	return files
}

func lookupDatabases() []lookupDatabase {
	allSizes := []uint16{24, 28, 32}
	lastOffset := uint32(len(conformanceData) - 1)

	return []lookupDatabase{
		{
			// A valid IPv4 tree. Its records include the node count, the
			// first data record value, and the last valid data offset.
			name:        "ipv4",
			ipVersion:   4,
			recordSizes: allSizes,
			networks: []lookupNetwork{
				{prefix: "1.2.3.4/32", record: dataRecord(0)},
				{prefix: "64.0.0.0/2", record: dataRecord(2)},
				{prefix: "128.0.0.0/1", record: dataRecord(lastOffset)},
			},
			vectors: []LookupVector{
				dataVector("1.2.3.4", 32, 0),
				emptyVector("1.2.3.5", 32),
				emptyVector("1.2.3.6", 31),
				emptyVector("0.0.0.0", 8),
				emptyVector("32.0.0.0", 3),
				dataVector("64.0.0.1", 2, 2),
				dataVector("127.255.255.255", 2, 2),
				dataVector("128.0.0.0", 1, int(lastOffset)),
				dataVector("255.255.255.255", 1, int(lastOffset)),
				// An IPv4 tree has no place for an IPv6 address.
				errorVector("2001:db8::1"),
			},
		},
		{
			// Each network has a record that is not valid. A reader must
			// reject each of these lookups.
			name:        "ipv4-bad-records",
			ipVersion:   4,
			recordSizes: allSizes,
			networks: []lookupNetwork{
				// The values from the node count + 1 through the node
				// count + 15 would point into the separator.
				{prefix: "0.0.0.0/3", record: nodeCountPlus(1)},
				{prefix: "32.0.0.0/3", record: nodeCountPlus(15)},
				// The first offset after the data section.
				{prefix: "64.0.0.0/3", record: dataRecord(lastOffset + 1)},
				{prefix: "96.0.0.0/3", record: dataRecord(lastOffset + 1000)},
			},
			vectors: []LookupVector{
				errorVector("0.0.0.1"),
				errorVector("32.0.0.1"),
				errorVector("64.0.0.1"),
				errorVector("96.0.0.1"),
			},
		},
		{
			// The path for 0.0.0.0 has 33 nodes. After the last bit of the
			// address, the record is still a node number.
			name:        "ipv4-deeper-than-address",
			ipVersion:   4,
			recordSizes: []uint16{24},
			networks: []lookupNetwork{
				{prefix: "0.0.0.0/32", deeper: true},
			},
			vectors: []LookupVector{
				errorVector("0.0.0.0"),
			},
		},
		{
			// The left record of the top node is 0, the number of the top
			// node. The search for 0.0.0.0 does not end.
			name:        "ipv4-record-zero",
			ipVersion:   4,
			recordSizes: []uint16{24},
			networks: []lookupNetwork{
				{prefix: "0.0.0.0/1", record: plainRecord(0)},
			},
			vectors: []LookupVector{
				errorVector("0.0.0.0"),
			},
		},
		{
			// 28-bit records with the high 4 bits set. In the node for 0/1,
			// only the left record has them. In the node for 128/1, only
			// the right record has them. With the high bits, each of these
			// records points after the data section. A reader that drops
			// the high bits, or that gives them to the other record, finds
			// data at 0.0.0.0 or at 192.0.0.0.
			name:        "high-bits",
			ipVersion:   4,
			recordSizes: []uint16{28},
			networks: []lookupNetwork{
				{prefix: "0.0.0.0/2", record: dataRecord(0x100_0000)},
				{prefix: "64.0.0.0/2", record: dataRecord(0)},
				{prefix: "128.0.0.0/2", record: dataRecord(2)},
				{prefix: "192.0.0.0/2", record: dataRecord(0x800_0000)},
			},
			vectors: []LookupVector{
				errorVector("0.0.0.0"),
				dataVector("64.0.0.0", 2, 0),
				dataVector("128.0.0.0", 2, 2),
				errorVector("192.0.0.0"),
			},
		},
		{
			// A valid IPv6 tree. The IPv4 addresses are below ::/96, and
			// two other networks share that subtree.
			name:        "ipv6",
			ipVersion:   6,
			recordSizes: allSizes,
			networks: []lookupNetwork{
				{prefix: "::102:304/128", record: dataRecord(0)},
				{prefix: "::4000:0/98", record: dataRecord(2)},
				{prefix: "2001:db8::/32", record: dataRecord(4)},
				{prefix: "fe80::1/128", record: dataRecord(lastOffset)},
				{prefix: "::ffff:0:0/96", alias: "::/96"},
				{prefix: "2002::/16", alias: "::/96"},
			},
			vectors: []LookupVector{
				// IPv4 addresses. The depth counts the 96 zero bits.
				dataVector("1.2.3.4", 128, 0),
				emptyVector("1.2.3.5", 128),
				emptyVector("9.9.9.9", 101),
				dataVector("64.1.2.3", 98, 2),
				// The same addresses in ::/96.
				dataVector("::102:304", 128, 0),
				dataVector("::4001:203", 98, 2),
				// The networks that share the IPv4 subtree.
				dataVector("::ffff:102:304", 128, 0),
				dataVector("2002:102:304::", 48, 0),
				dataVector("2002:4000::", 18, 2),
				emptyVector("2002:909:909::", 21),
				// Other IPv6 addresses.
				dataVector("2001:db8::1", 32, 4),
				emptyVector("2001:db9::", 32),
				dataVector("fe80::1", 128, int(lastOffset)),
				emptyVector("fe80::", 128),
				emptyVector("8000::", 2),
			},
		},
		{
			// The search for an IPv4 address ends at the record for ::/64,
			// before it uses the 96 zero bits.
			name:        "ipv6-data-before-ipv4",
			ipVersion:   6,
			recordSizes: []uint16{24},
			networks: []lookupNetwork{
				{prefix: "::/64", record: dataRecord(0)},
			},
			vectors: []LookupVector{
				dataVector("1.2.3.4", 64, 0),
				dataVector("255.255.255.255", 64, 0),
				dataVector("::1", 64, 0),
				emptyVector("8000::", 1),
			},
		},
		{
			// The same, but the record for ::/64 has no data.
			name:        "ipv6-empty-before-ipv4",
			ipVersion:   6,
			recordSizes: []uint16{24},
			networks: []lookupNetwork{
				{prefix: "::/64", record: emptyRecord},
				{prefix: "8000::/1", record: dataRecord(0)},
			},
			vectors: []LookupVector{
				emptyVector("1.2.3.4", 64),
				emptyVector("::1", 64),
				dataVector("8000::", 1, 0),
			},
		},
		{
			// The path for :: has 129 nodes.
			name:        "ipv6-deeper-than-address",
			ipVersion:   6,
			recordSizes: []uint16{24},
			networks: []lookupNetwork{
				{prefix: "::/128", deeper: true},
			},
			vectors: []LookupVector{
				errorVector("::"),
				errorVector("0.0.0.0"),
			},
		},
	}
}

func dataVector(address string, depth, offset int) LookupVector {
	return LookupVector{Address: address, Result: lookupResultData, Depth: &depth, Offset: &offset}
}

func emptyVector(address string, depth int) LookupVector {
	return LookupVector{Address: address, Result: lookupResultEmpty, Depth: &depth}
}

func errorVector(address string) LookupVector {
	return LookupVector{Address: address, Result: lookupResultError}
}

// dataRecord is a record that points to the given offset in the data section.
func dataRecord(offset uint32) func(uint32) uint32 {
	return func(nodeCount uint32) uint32 { return nodeCount + dataSeparatorSize + offset }
}

// emptyRecord is a record that is equal to the node count.
func emptyRecord(nodeCount uint32) uint32 { return nodeCount }

func nodeCountPlus(n uint32) func(uint32) uint32 {
	return func(nodeCount uint32) uint32 { return nodeCount + n }
}

func plainRecord(value uint32) func(uint32) uint32 {
	return func(uint32) uint32 { return value }
}

// buildLookupDB writes the search tree of db with the given record size, the
// separator, the data section, and the metadata.
func buildLookupDB(db lookupDatabase, recordSize uint16) []byte {
	nodes := buildLookupTree(db)
	//nolint:gosec // the trees have a few hundred nodes at most.
	nodeCount := uint32(len(nodes))

	var buf bytes.Buffer
	for _, node := range nodes {
		var records [2]uint32
		for bit := range records {
			switch {
			case node.children[bit] != nil:
				records[bit] = node.children[bit].number
			case node.records[bit] != nil:
				records[bit] = node.records[bit](nodeCount)
			default:
				records[bit] = nodeCount
			}
		}
		buf.Write(lookupNodeBytes(recordSize, records[0], records[1]))
	}

	buf.Write(make([]byte, dataSeparatorSize))
	if db.data == "" {
		buf.WriteString(conformanceData)
	} else {
		buf.WriteString(db.data)
	}

	entries := metadataEntries(nodeCount, 1_000_000_000, db.ipVersion, metadataKeysStandard)
	replaceMetadataValue(entries, "record_size", func(b []byte) int {
		return writeUint16(b, recordSize)
	})
	metadata := make([]byte, 1024)
	buf.Write(metadata[:writeMetadataBlockWithEntries(metadata, entries)])

	return buf.Bytes()
}

// buildLookupTree returns the nodes of the tree for db. The top node is first,
// and the number of each node is its index.
func buildLookupTree(db lookupDatabase) []*lookupTreeNode {
	nodes := []*lookupTreeNode{{}}
	newNode := func() *lookupTreeNode {
		//nolint:gosec // the trees have a few hundred nodes at most.
		node := &lookupTreeNode{number: uint32(len(nodes))}
		nodes = append(nodes, node)
		return node
	}

	// parent returns the node that holds the record for prefix, and the bit
	// that selects the record. It makes the nodes on the path.
	parent := func(prefix string) (*lookupTreeNode, int) {
		bits := lookupPrefixBits(db.ipVersion, prefix)
		node := nodes[0]
		for _, bit := range bits[:len(bits)-1] {
			if node.records[bit] != nil {
				panic("a shorter network has a record on the path of " + prefix)
			}
			if node.children[bit] == nil {
				node.children[bit] = newNode()
			}
			node = node.children[bit]
		}
		last := bits[len(bits)-1]
		if node.children[last] != nil || node.records[last] != nil {
			panic("the record for " + prefix + " is already set")
		}
		return node, last
	}

	for _, network := range db.networks {
		if network.alias != "" {
			continue
		}
		node, bit := parent(network.prefix)
		if network.deeper {
			node.children[bit] = newNode()
		} else {
			node.records[bit] = network.record
		}
	}

	// The nodes that the aliases share exist now.
	for _, network := range db.networks {
		if network.alias == "" {
			continue
		}
		target := nodes[0]
		for _, bit := range lookupPrefixBits(db.ipVersion, network.alias) {
			target = target.children[bit]
			if target == nil {
				panic("no node is below " + network.alias)
			}
		}
		node, bit := parent(network.prefix)
		node.children[bit] = target
	}

	return nodes
}

// lookupPrefixBits returns the bits of prefix, most significant first.
func lookupPrefixBits(ipVersion uint16, prefix string) []int {
	parsed := netip.MustParsePrefix(prefix)
	if parsed.Bits() == 0 {
		panic("the prefix " + prefix + " has no bits")
	}
	if parsed.Addr().Is4() != (ipVersion == 4) {
		panic("the prefix " + prefix + " does not match the IP version of the tree")
	}
	address := parsed.Addr().AsSlice()
	bits := make([]int, parsed.Bits())
	for i := range bits {
		bits[i] = int(address[i/8]>>(7-i%8)) & 1
	}
	return bits
}

// lookupNodeBytes returns the bytes of a node. See "Node Layout" in the
// specification.
func lookupNodeBytes(recordSize uint16, left, right uint32) []byte {
	if recordSize < 32 && (left>>recordSize != 0 || right>>recordSize != 0) {
		panic(fmt.Sprintf("the records %d and %d do not fit in %d bits", left, right, recordSize))
	}
	switch recordSize {
	case 24:
		return slices.Concat(uint24Bytes(left), uint24Bytes(right))
	case 28:
		middle := byte((left>>24)&0x0F)<<4 | byte((right>>24)&0x0F)
		return slices.Concat(uint24Bytes(left), []byte{middle}, uint24Bytes(right))
	case 32:
		return binary.BigEndian.AppendUint32(binary.BigEndian.AppendUint32(nil, left), right)
	default:
		panic(fmt.Sprintf("unsupported record size %d", recordSize))
	}
}

// uint24Bytes returns the low 24 bits of value, most significant byte first.
func uint24Bytes(value uint32) []byte {
	return []byte{byte((value >> 16) & 0xFF), byte((value >> 8) & 0xFF), byte(value & 0xFF)}
}
