#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
good=$(python3 "$ROOT/scripts/assembly_verification/easm_preserve_parametric.py" "$ROOT/test/fixtures/easm/frames_preservation_and_guards/preserve_good.easm")
python3 -c 'import json,sys; a=json.loads(sys.argv[1]); assert a["results"][0]["status"] == "proved"' "$good"
set +e
bad=$(python3 "$ROOT/scripts/assembly_verification/easm_preserve_parametric.py" "$ROOT/test/fixtures/easm/frames_preservation_and_guards/preserve_bad.easm")
status=$?
set -e
python3 -c 'import json,sys; a=json.loads(sys.argv[1]); assert a["results"][0]["status"] == "diverged"' "$bad"
[ "$status" -eq 1 ]
echo "easm_preserve_parametric_smoke OK"
