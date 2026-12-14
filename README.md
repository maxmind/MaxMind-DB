MaxMind DB is a binary file format that stores data indexed by IP address
subnets (IPv4 or IPv6).

This repository contains the spec for that format as well as test databases.

Some structurally well-formed databases under `test-data/` are deliberately
hostile and can exhaust an unprotected reader. Do not fully decode every fixture
without resource controls. See the
[denial-of-service test data](test-data/README.md#denial-of-service-test-data)
documentation.

# Generating Test Data

The `write-test-data` command generates the MMDB test files under `test-data/`
and `bad-data/`.

When run from anywhere inside this repository, it auto-detects the repo root and
uses default paths:

```bash
go run ./cmd/write-test-data
```

You can override any path with flags:

```bash
go run ./cmd/write-test-data \
  -source ./source-data \
  -target /tmp/test-out \
  -bad-data /tmp/bad-out
```

# Conformance Cases

The `conformance` directory has cases that each reader can run: a database, an
input, and the result that the spec requires. See
[conformance/README.md](conformance/README.md).

# Lean Model

The `lean` directory has a model of the format in Lean 4. Parts of it have
proofs that Lean checks. See [lean/README.md](lean/README.md).

The `model-diff` command compares the model with a reader on the test databases,
on mutants of them, and on generated databases. See
[conformance/README.md](conformance/README.md#comparison-of-a-reader-with-the-model).

# Copyright and License

This software is Copyright (c) 2013 - 2026 by MaxMind, Inc.

This is free software, licensed under the
[Apache License, Version 2.0](LICENSE-APACHE) or the [MIT License](LICENSE-MIT),
at your option.
