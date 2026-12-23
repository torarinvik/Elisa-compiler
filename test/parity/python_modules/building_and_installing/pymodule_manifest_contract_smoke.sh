#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for invalid_default in negative_unsigned out_of_range bad_escape; do
    if bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule \
        -o "$WORK/$invalid_default.json" \
        "$ROOT/test/repro/python_modules/default_values/pymodule_defaults_${invalid_default}.elisa" \
        >"$WORK/${invalid_default}.log" 2>&1; then
        echo "$invalid_default default unexpectedly accepted by pymodule" >&2
        exit 1
    fi
    # A default that does not fit its parameter's type is refused where the function is checked.
    reason='only literal scalar/text or recursively literal container defaults'
    [[ "$invalid_default" != out_of_range ]] || reason='integer literal 128 does not fit in i8'
    grep -Fq "$reason" "$WORK/${invalid_default}.log"
done

record_source="$ROOT/test/repro/python_modules/error_payloads/pymodule_error_struct_return.elisa"
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/records.json" "$record_source"
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-c -o "$WORK/records.c" "$record_source"
grep -Fq 'native_status = elisa_pymodule_error_struct_return_checked(&result' "$WORK/records.c"

if [[ -n "${PYTHON_BIN:-}" ]]; then
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/error_struct_return.so" "$record_source"
    PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'CHECK'
import error_struct_return as module

saved = module.batch(5)
assert module.batch(8) == {"values": [8, 9]}
assert saved == {"values": [5, 6]}
assert module.checked(17) == {"x": 17}
assert module.summary(5) == {"value": 5, "total": 10, "previous": 4}
for call, expected in [(module.fail, 1), (lambda: module.checked(-4), -4)]:
    try:
        call()
    except module.PointError as error:
        assert error.payload == {"x": expected}
    else:
        raise AssertionError("missing error with record payload")
try:
    module.summary(-1)
except module.Invalid:
    pass
else:
    raise AssertionError("missing status-only error")
assert module.summary(3)["total"] == 6
CHECK
fi

for invalid_shape in error_fixed_array_return mutable_darray_ref unsupported_struct_list_element unsupported_struct_list_return unsupported_dict_struct_list; do
    if bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule \
        -o "$WORK/$invalid_shape.json" \
        "$ROOT/test/repro/python_modules/unsupported_shapes/pymodule_${invalid_shape}.elisa" \
        >"$WORK/${invalid_shape}.log" 2>&1; then
        echo "$invalid_shape unexpectedly accepted by pymodule" >&2
        exit 1
    fi
done
grep -Fq 'does not support fixed-array returns for error targets' "$WORK/error_fixed_array_return.log"
grep -Fq 'does not support mutable darray references' "$WORK/mutable_darray_ref.log"
grep -Fq 'darray element contains an unsupported Python aggregate shape' "$WORK/unsupported_struct_list_element.log"
grep -Fq 'darray element contains an unsupported Python aggregate shape' "$WORK/unsupported_struct_list_return.log"
grep -Fq 'supports nested darray dictionary values up to eight levels' "$WORK/unsupported_dict_struct_list.log"

for invalid_shape in error_fixed_array_return mutable_darray_ref unsupported_struct_list_element unsupported_struct_list_return unsupported_dict_struct_list; do
    if bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-c \
        -o "$WORK/${invalid_shape}.c" \
        "$ROOT/test/repro/python_modules/unsupported_shapes/pymodule_${invalid_shape}.elisa" \
        >"$WORK/${invalid_shape}-c.log" 2>&1; then
        echo "$invalid_shape unexpectedly accepted by pymodule-c" >&2
        exit 1
    fi
done
grep -Fq 'darray element contains an unsupported Python aggregate shape' "$WORK/unsupported_struct_list_element-c.log"

echo "pymodule manifest-contract diagnostics OK"
