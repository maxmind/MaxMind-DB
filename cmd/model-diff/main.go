// model-diff compares the Lean model of the specification with a reader.
//
// It runs the program mmdb-model and an adapter program for a reader on the
// same database and the same commands, and it reports each difference in
// their output. The databases are the files on the command line, mutants of
// those files, and databases that mmdbwriter generates from random data.
//
// conformance/README.md describes the commands and the output of an adapter.
package main

import (
	"bytes"
	"context"
	"flag"
	"fmt"
	"math/rand/v2"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"
)

type config struct {
	model     string
	modelArgs []string
	reader    string
	timeout   time.Duration
	tempDir   string
}

// A job is one database to compare. The commands come from a database that
// the Go reader can open: the file itself, or the file before the mutation.
type job struct {
	name     string
	raw      []byte
	commands []string
	// expected has the model output line for a command, for a generated
	// database. The data offset in that line is a "*".
	expected map[string]string
}

type difference struct {
	kind   string
	major  bool
	name   string
	model  string
	reader string
}

type options struct {
	model, reader      string
	libmaxminddb       bool
	mutants, generated int
	seed               uint64
	workers            int
	timeout            time.Duration
	files              []string
}

func main() {
	var opts options
	flag.StringVar(&opts.model, "model", "", "The mmdb-model program")
	flag.StringVar(&opts.reader, "reader", "", "The adapter program of a reader")
	flag.BoolVar(
		&opts.libmaxminddb,
		"libmaxminddb",
		false,
		"The reader is libmaxminddb: the model uses its depth rule and cuts "+
			"metadata strings at a NUL byte",
	)
	flag.IntVar(&opts.mutants, "mutants", 0, "The number of mutants of each file")
	flag.IntVar(&opts.generated, "generated", 0, "The number of generated databases")
	flag.Uint64Var(
		&opts.seed, "seed", 1, "The seed for the mutants and the generated databases",
	)
	flag.IntVar(
		&opts.workers, "workers", runtime.NumCPU(), "The number of comparisons at one time",
	)
	flag.DurationVar(
		&opts.timeout, "timeout", 2*time.Minute, "The time limit for one program run",
	)
	flag.Parse()
	opts.files = flag.Args()

	if opts.model == "" || opts.reader == "" {
		fmt.Fprintln(
			os.Stderr,
			"usage: model-diff -model PROGRAM -reader PROGRAM [options] [database...]",
		)
		flag.PrintDefaults()
		os.Exit(2)
	}

	os.Exit(run(opts))
}

// run returns the exit status: 0 for no major difference, 1 for a major
// difference, and 2 for an error.
func run(opts options) int {
	tempDir, err := os.MkdirTemp("", "model-diff")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 2
	}
	defer os.RemoveAll(tempDir)

	cfg := config{
		model: opts.model, reader: opts.reader, timeout: opts.timeout, tempDir: tempDir,
	}
	if opts.libmaxminddb {
		cfg.modelArgs = []string{"--libmaxminddb"}
	}

	jobs := make(chan job)
	results := make(chan []difference)
	var wg sync.WaitGroup
	for worker := range opts.workers {
		wg.Go(func() {
			for j := range jobs {
				results <- compare(cfg, worker, j)
			}
		})
	}
	var produceErr error
	go func() {
		produceErr = produceJobs(cfg, jobs, opts.files, opts.mutants, opts.generated, opts.seed)
		close(jobs)
		wg.Wait()
		close(results)
	}()

	count := 0
	var all []difference
	for differences := range results {
		count++
		all = append(all, differences...)
	}

	// The channel of results is closed after the producer has ended.
	if produceErr != nil {
		fmt.Fprintln(os.Stderr, produceErr)
		return 2
	}
	if report(count, all) {
		return 1
	}
	return 0
}

func produceJobs(
	cfg config,
	jobs chan<- job,
	files []string,
	mutants, generated int,
	seed uint64,
) error {
	for _, file := range files {
		//nolint:gosec // the files are the arguments of a developer tool.
		raw, err := os.ReadFile(file)
		if err != nil {
			return fmt.Errorf("reading a database: %w", err)
		}
		name := filepath.Base(file)
		commands := commandsFor(cfg, raw)
		jobs <- job{name: name, raw: raw, commands: commands}

		//nolint:gosec // the mutants must be the same for the same seed.
		rng := rand.New(rand.NewPCG(seed, hashName(name)))
		regions := mutationRegions(raw)
		for i := range mutants {
			mutant, note := mutate(rng, raw, regions)
			jobs <- job{
				name:     fmt.Sprintf("%s mutant %d (%s)", name, i, note),
				raw:      mutant,
				commands: commands,
			}
		}
	}

	//nolint:gosec // the databases must be the same for the same seed.
	rng := rand.New(rand.NewPCG(seed, 0x67656e))
	for i := range generated {
		raw, expected, err := generateDatabase(rng)
		if err != nil {
			return fmt.Errorf("generating a database: %w", err)
		}
		commands := commandsFor(cfg, raw)
		for command := range expected {
			commands = append(commands, command)
		}
		slices.Sort(commands)
		jobs <- job{
			name:     fmt.Sprintf("generated database %d (seed %d)", i, seed),
			raw:      raw,
			commands: commands,
			expected: expected,
		}
	}
	return nil
}

// compare runs the model and the reader on one database and returns the
// differences.
func compare(cfg config, worker int, j job) []difference {
	path := filepath.Join(cfg.tempDir, fmt.Sprintf("worker-%d.mmdb", worker))
	if err := os.WriteFile(path, j.raw, 0o600); err != nil {
		return []difference{{kind: "cannot write the database", major: true, name: j.name}}
	}

	input := []byte(strings.Join(j.commands, "\n") + "\n")
	modelArgs := append(append([]string{"run"}, cfg.modelArgs...), path)
	modelLines, modelErr := runProgram(cfg, cfg.model, modelArgs, input)
	readerLines, readerErr := runProgram(cfg, cfg.reader, []string{path}, input)

	var differences []difference
	add := func(kind string, major bool, modelLine, readerLine string) {
		differences = append(differences, difference{
			kind: kind, major: major, name: j.name, model: modelLine, reader: readerLine,
		})
	}

	if modelErr != nil {
		add("the model failed", true, modelErr.Error(), "")
	}
	if readerErr != nil {
		add("the reader failed", true, "", readerErr.Error())
	}
	if modelErr != nil || readerErr != nil {
		return differences
	}

	if len(j.expected) > 0 {
		modelByCommand := map[string]string{}
		for _, line := range modelLines {
			fields := strings.Fields(line)
			if len(fields) >= 2 && fields[0] == "L" {
				modelByCommand[fields[0]+" "+fields[1]] = line
			}
		}
		for command, want := range j.expected {
			got := modelByCommand[command]
			// A generated value can be more than the limits of a reader
			// permit. The database is still valid.
			if strings.HasSuffix(got, " err limit") {
				continue
			}
			if withoutOffset(got) != want {
				add("the model does not give the value that the writer got", true, got, want)
			}
		}
	}

	if lazyMetadata(modelLines, readerLines) {
		add(kindLazyMetadata, false, first(modelLines), first(readerLines))
		return differences
	}

	if len(modelLines) != len(readerLines) {
		kind := "different number of output lines"
		if len(modelLines) > 0 && len(readerLines) > 0 {
			kind = classify(modelLines[0], readerLines[0])
		}
		add(kind, true, first(modelLines), first(readerLines))
		return differences
	}

	seen := map[string]bool{}
	for i := range modelLines {
		modelLine, readerLine := modelLines[i], readerLines[i]
		if modelLine == readerLine {
			continue
		}
		kind := classify(modelLine, readerLine)
		if kind == "" || seen[kind] {
			continue
		}
		seen[kind] = true
		add(kind, kind != kindErrorClass, modelLine, readerLine)
	}
	return differences
}

const (
	kindErrorClass   = "both reject, with a different error class"
	kindLazyMetadata = "open: the reader opens a database whose metadata does not decode in full"
)

// lazyMetadata reports a known difference. The model decodes the whole
// metadata map when it opens a database. A reader can decode only the keys
// that it knows, and skip the other values without following the pointers in
// them. Such a reader opens a database that the model rejects, and it then
// fails when it decodes the whole metadata.
func lazyMetadata(modelLines, readerLines []string) bool {
	if !strings.HasPrefix(first(modelLines), "OPEN err") || first(readerLines) != "OPEN ok" {
		return false
	}
	for _, line := range readerLines {
		if strings.HasPrefix(line, "METALIST err") {
			return true
		}
	}
	return false
}

// classify names the difference between two output lines. It returns "" for
// two lines that both report a failed open.
func classify(modelLine, readerLine string) string {
	modelOK, readerOK := lineIsOK(modelLine), lineIsOK(readerLine)
	prefix := "command"
	switch {
	case strings.HasPrefix(modelLine, "OPEN"):
		if !modelOK && !readerOK {
			return ""
		}
		prefix = "open"
	case strings.HasPrefix(modelLine, "META "):
		return "the metadata values differ"
	case strings.HasPrefix(modelLine, "METALIST"):
		prefix = "metadata list"
	default:
	}

	switch {
	case modelOK && readerOK:
		return prefix + ": the results differ"
	case modelOK:
		return prefix + ": the reader rejects, the model accepts"
	case readerOK:
		return prefix + ": the reader accepts, the model rejects"
	default:
		return kindErrorClass
	}
}

func lineIsOK(line string) bool {
	return strings.Contains(line, " ok") || strings.Contains(line, " notfound ") ||
		strings.HasPrefix(line, "META ")
}

// withoutOffset replaces the data offset in a "found" line with a "*".
func withoutOffset(line string) string {
	fields := strings.Fields(line)
	for i, field := range fields {
		if field == "found" && i+2 < len(fields) {
			fields[i+2] = "*"
			break
		}
	}
	return strings.Join(fields, " ")
}

func first(lines []string) string {
	if len(lines) == 0 {
		return ""
	}
	return lines[0]
}

// runProgram runs a program with the commands as its input and returns its
// output lines.
func runProgram(cfg config, program string, args []string, input []byte) ([]string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), cfg.timeout)
	defer cancel()

	//nolint:gosec // the programs are the arguments of a developer tool.
	cmd := exec.CommandContext(ctx, program, args...)
	cmd.Stdin = bytes.NewReader(input)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	output, err := cmd.Output()
	if ctx.Err() != nil {
		return nil, fmt.Errorf("no result after %s", cfg.timeout)
	}
	if err != nil {
		return nil, fmt.Errorf("%w: %s", err, truncate(stderr.String(), 2000))
	}
	if stderr.Len() > 0 {
		return nil, fmt.Errorf("output on the standard error: %s", truncate(stderr.String(), 2000))
	}
	return strings.Split(strings.TrimRight(string(output), "\n"), "\n"), nil
}

// report prints the differences and returns true if one of them is major.
func report(count int, all []difference) bool {
	counts := map[string]int{}
	examples := map[string][]difference{}
	major := false
	for _, d := range all {
		counts[d.kind]++
		if len(examples[d.kind]) < 3 {
			examples[d.kind] = append(examples[d.kind], d)
		}
		major = major || d.major
	}

	fmt.Printf("%d databases compared\n", count)
	kinds := make([]string, 0, len(counts))
	for kind := range counts {
		kinds = append(kinds, kind)
	}
	slices.Sort(kinds)
	for _, kind := range kinds {
		fmt.Printf("\n%d x %s\n", counts[kind], kind)
		for _, d := range examples[kind] {
			fmt.Printf("  %s\n    model:  %s\n    reader: %s\n",
				d.name, truncate(d.model, 300), truncate(d.reader, 300))
		}
	}
	if len(all) == 0 {
		fmt.Println("no differences")
	}
	return major
}

func truncate(s string, limit int) string {
	if len(s) <= limit {
		return s
	}
	return s[:limit] + "..."
}

func hashName(name string) uint64 {
	var hash uint64 = 14695981039346656037
	for _, b := range []byte(name) {
		hash = (hash ^ uint64(b)) * 1099511628211
	}
	return hash
}
