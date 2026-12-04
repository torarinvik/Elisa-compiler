#!/usr/bin/env bash
# An optional in a native extern signature crosses the C boundary only when its payload
# is a pointer with a spare null. Both compilers accept the handle, function and
# reference forms and reject every other payload with the same message.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
tmp_root="$(cd -P -- "${TMPDIR:-/tmp}" && pwd)"
WORK="$(mktemp -d "$tmp_root/elisa-extern-optional.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
python3 - "$STAGE0" "$STAGE1" "$WORK" <<'PY'
from pathlib import Path
import subprocess, sys
stage0, stage1, work = sys.argv[1:]
work = Path(work)
main = '\ndef main() -> i32:\n    return 0\n'
accepted = {
    'handle_return': 'extern Handle\nextern lookup(name: cstr) -> Handle?\n',
    'handle_and_function_params': 'extern Handle\ntype Callback = fn(i32) -> void\nextern install(callback: Callback?, handle: Handle?) -> mutable void&?\n',
    'generic_declaration': 'extern first[T](items: darray[T]) -> T?\n',
}
rejected = {
    'cstr_return': ('extern getenv(name: cstr) -> cstr?\n', 'return type of extern "getenv" cannot be the optional type cstr?'),
    'scalar_return': ('extern count() -> i64?\n', 'return type of extern "count" cannot be the optional type i64?'),
    'alias_param': ('type Count = i64\nextern take(count: Count?) -> void\n', 'parameter "count" of extern "take" cannot be the optional type i64?'),
    'struct_param': ('struct Point:\n    x: i32\n    y: i32\nextern draw(point: Point?) -> void\n', 'parameter "point" of extern "draw" cannot be the optional type Point?'),
}
def compile_both(name, text, extension='.elisa'):
    source = work / (name + extension); source.write_text(text if extension == '.elisai' else text + main)
    return [subprocess.run([compiler, '-emit', 'obj', '-o', str(work / 'out.o'), str(source)], capture_output=True, timeout=60) for compiler in (stage0, stage1)]
for name, text in accepted.items():
    results = compile_both(name, text)
    assert all(result.returncode == 0 for result in results), (name, [result.stderr for result in results])
    print(f'{name}: accepted by stage0 and stage1 PASS', flush=True)
results = compile_both('interface_declaration', 'extern maybe_count() -> i64?\n', '.elisai')
assert all(result.returncode == 0 for result in results), [result.stderr for result in results]
print('interface_declaration: accepted by stage0 and stage1 PASS', flush=True)
for name, (text, expected) in rejected.items():
    results = compile_both(name, text)
    assert all(result.returncode != 0 for result in results), (name, [result.returncode for result in results])
    assert all(expected.encode() in result.stderr for result in results), (name, [result.stderr for result in results])
    assert results[0].stderr == results[1].stderr, (name, results[0].stderr, results[1].stderr)
    print(f'{name}: stage0/stage1 byte-identical rejection PASS', flush=True)
PY
