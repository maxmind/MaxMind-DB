#!/bin/sh
# Builds the model, checks the proofs, and runs the model on the conformance
# vectors. Run it from this directory.
set -e

# A proof with a hole still builds, with a warning. Reject it here.
if grep -n 'sorry' MaxMindDB/*.lean MaxMindDB.lean Main.lean; then
    echo "error: a file has a proof with a hole" >&2
    exit 1
fi

lake build

# Each main theorem can depend only on the three standard axioms.
lake env lean Audit.lean > audit.out
cat audit.out
if grep -o '\[.*\]' audit.out | tr -d '[] ' | tr ',' '\n' |
    grep -v -x -e propext -e Classical.choice -e Quot.sound; then
    echo "error: a theorem depends on an axiom that is not standard" >&2
    exit 1
fi
rm audit.out

lake exe mmdb-model check ../conformance/lookup/vectors.jsonl
lake exe mmdb-model check ../conformance/decode/vectors.jsonl
