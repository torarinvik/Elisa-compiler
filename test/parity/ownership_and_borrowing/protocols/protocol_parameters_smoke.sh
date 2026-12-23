#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Protocol value parameters specialize by receiver; execute both compiler outputs.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
python3 "$ROOT/test/proofs/semantic_ownership/protocol_declarations/check_protocol_parameter_generic_owner_identity.py"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
runtime="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
clang -c "$ROOT/test/parity/profile_hooks.c" -o "$WORK/hooks.o"

# A unit of Stage1 shows another object only what it exports; one of Stage0 also shows a function
# that passes a protocol's package, and exports none. Prints SOURCE, or for Stage1 a file that
# includes it and exports the functions which another unit of these checks calls. One that performs
# Adjust or Checkpoint needs a handler of its caller, and only its own unit calls it.
unit_source() { # STAGE SOURCE
    local exported="$WORK/exported/$2"
    if [[ "$1" == 0 ]]; then
        echo "$2"
        return
    fi
    mkdir -p "$(dirname "$exported")"
    {
        echo "include \"$2\""
        awk '/^def (run|consume|choose|choose_reader|select_effect_reader|cancel_case|resume_case|inspect|replay|stop|read_first)[(]/ && /dyn / && !/can[[ ](Adjust|Checkpoint)/ {
            split(substr($0, 5), name, "(")
            sub(/( can\[[^:]*\])?:$/, "")
            print "export fn " substr($0, 5) " = " name[1]
        }' "$2"
    } > "$exported"
    echo "$exported"
}
for fixture in protocol_value_parameters protocol_parameter_in_module protocol_reference_parameter dynamic_protocol_dispatch dynamic_protocol_exclusive dynamic_protocol_owned dynamic_protocol_handler dynamic_protocol_method_handler dynamic_protocol_generic_handlers dynamic_protocol_caller_handler dynamic_protocol_associated_types dynamic_protocol_hidden dynamic_protocol_errors dynamic_protocol_registry dynamic_protocol_region dynamic_protocol_owned_region dynamic_protocol_module dynamic_protocol_qualified_associated dynamic_protocol_generic_associated dynamic_protocol_enum_payloads; do
    optimizations=(O0)
    if [[ "$fixture" == dynamic_protocol_caller_handler || "$fixture" == dynamic_protocol_generic_associated || "$fixture" == dynamic_protocol_enum_payloads ]]; then
        optimizations+=(O2)
    fi
    for optimization in "${optimizations[@]}"; do
        for stage in 0 1; do
            compiler="$STAGE0"
            [[ "$stage" == 0 ]] || compiler="$STAGE1"
            if ! "$compiler" -emit obj "-$optimization" -o "$WORK/values$stage.o" "$ROOT/test/differential/cases/protocols_and_impls/$fixture.elisa" > "$WORK/compile.log" 2>&1; then
                cat "$WORK/compile.log" >&2
                exit 1
            fi
            if [[ "$fixture" == dynamic_protocol_caller_handler ]] && grep -Fq 'can block grants can[Adjust] redundantly' "$WORK/compile.log"; then
                cat "$WORK/compile.log" >&2
                exit 1
            fi
            if [[ "$fixture" == dynamic_protocol_caller_handler && "$optimization" == O0 ]]; then
                "$compiler" -emit llvm -O0 -o "$WORK/callback-layout.ll" "$ROOT/test/differential/cases/protocols_and_impls/$fixture.elisa"
                python3 - "$WORK/callback-layout.ll" <<'PYTHON'
import re
import sys
from pathlib import Path

ir = Path(sys.argv[1]).read_text()
environments = re.findall(r"^\s*%lambda(?:_\d+)?\.env\d* = (.*)$", ir, re.MULTILINE)
if not environments or any(not re.match(r"alloca \{ (?:i64|ptr) \}(?:,|$)", row) for row in environments):
    raise SystemExit(f"callback environments must store only the captured scalar or reference: {environments}")
PYTHON
            fi
            clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/values$stage" "$WORK/values$stage.o" "$WORK/hooks.o" "$runtime"
            if ! "$WORK/values$stage" > "$WORK/output$stage"; then
                echo "$fixture: stage$stage runtime failed at $optimization" >&2
                exit 1
            fi
            printf '%s: stage%s runtime PASS at %s\n' "$fixture" "$stage" "$optimization"
        done
        cmp "$WORK/output0" "$WORK/output1"
    done
done
# A variant, a forwarded result and a local alias must all retain the
# receiver's borrow. Storing the variant in caller storage also escapes.
enum_fixture="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_enum_payloads.elisa"
for form in direct alias helper store destroyed destroyed_helper destroyed_array returned_region; do
    expected='function-local storage'
    sed '/^def main/,$d' "$enum_fixture" > "$WORK/enum-$form.elisa"
    case "$form" in
        direct)
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def escape() -> Term:
    receiver = Source{number: 2}
    Term.ReadOnly(dyn Initial(&receiver))
ELISA
            ;;
        alias)
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def escape() -> Term:
    receiver = Source{number: 2}
    package = dyn Initial(&receiver)
    term = Term.ReadOnly(objective: package)
    term
ELISA
            ;;
        helper)
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def escape() -> Term:
    receiver = Source{number: 2}
    read_only(&receiver)
ELISA
            ;;
        store)
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def store(target: mutable Term&) -> void:
    receiver = Source{number: 2}
    target <- Term.ReadOnly(dyn Initial(&receiver))
ELISA
            ;;
        destroyed|destroyed_helper)
            expected='region dependency facts were invalidated'
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region scratch(1024)
    receiver: Source& @scratch = new[scratch] Source{number: 2}
    term = Term.ReadOnly(dyn Initial(receiver))
    destroy scratch
    evaluate(term).i32()
ELISA
            if [[ "$form" == destroyed_helper ]]; then
                sed 's/term = Term.ReadOnly(dyn Initial(receiver))/term = read_only(receiver)/' "$WORK/enum-$form.elisa" > "$WORK/helper-region.elisa"
                mv "$WORK/helper-region.elisa" "$WORK/enum-$form.elisa"
            fi
            ;;
        destroyed_array)
            expected='region dependency facts were invalidated'
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region scratch(1024)
    receiver: Source& @scratch = new[scratch] Source{number: 2}
    terms: Term[1] = [Term.ReadOnly(dyn Initial(receiver))]
    destroy scratch
    match terms[0]:
        Term.ReadOnly(objective):
            objective.run(3).i32()
        _:
            0
ELISA
            ;;
        returned_region)
            expected='region dependency facts include local region "scratch"'
            cat >> "$WORK/enum-$form.elisa" <<'ELISA'
def escape() -> Term can[Memory.Allocate, Abort.Panic]:
    region scratch(1024)
    receiver: Source& @scratch = new[scratch] Source{number: 2}
    Term.ReadOnly(dyn Initial(receiver))
ELISA
            ;;
    esac
    for compiler in "$STAGE0" "$STAGE1"; do
        for optimization in O0 O2; do
            output="$WORK/enum-$form.o"
            if "$compiler" -emit obj "-$optimization" -o "$output" "$WORK/enum-$form.elisa" > "$WORK/enum.log" 2>&1; then
                echo "$compiler accepted the invalid $form enum payload lifetime" >&2
                exit 1
            fi
            [[ ! -e "$output" ]] || failed_here
            grep -q "$expected" "$WORK/enum.log" || { cat "$WORK/enum.log" >&2; exit 1; }
        done
    done
done
# Explicit generic arguments must agree with the package's associated type.
generic_fixture="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_generic_associated.elisa"
sed 's/obtain\[i64\](wide)/obtain[i32](wide)/' "$generic_fixture" > "$WORK/wrong-associated-width.elisa"
for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -O2 -o "$WORK/wrong-associated-width.o" "$WORK/wrong-associated-width.elisa" > "$WORK/compile.log" 2>&1; then
        echo "accepted a dynamic protocol with the wrong associated type: $compiler" >&2
        exit 1
    fi
    if [[ -e "$WORK/wrong-associated-width.o" ]] || ! grep -E 'argument 1 to "obtain" expects .*i32.*, got .*i64' "$WORK/compile.log"; then
        cat "$WORK/compile.log" >&2
        exit 1
    fi
done

# A module's package cannot be passed to a same-named root protocol.
awk '
    /^def main/ { print "def consume(reader: dyn Reader) -> i32:"; print "    reader.read()"; print "" }
    /^    ordinary =/ { print "    return consume(imported)"; exit }
    { print }
' "$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_module.elisa" > "$WORK/cross-module.elisa"
for compiler in "$STAGE0" "$STAGE1"; do
    mode=semantic
    [[ "$compiler" == "$STAGE0" ]] || mode=check
    if "$compiler" -emit "$mode" "$WORK/cross-module.elisa" > "$WORK/module.log" 2>&1; then
        echo "$compiler accepted a package for the wrong protocol declaration" >&2
        exit 1
    fi
    grep -Eq 'argument 1 to "consume" expects dyn Reader, got dyn Library(\.|::)Reader' "$WORK/module.log" || { cat "$WORK/module.log" >&2; exit 1; }
done
# A same-named concrete type cannot supply a different module's implementation.
sed 's/dyn Library :: Reader(\&remote)/dyn Library :: Reader(\&local)/' "$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_module.elisa" > "$WORK/wrong-receiver.elisa"
sed 's/constant = Sources::Constant/constant = Other::Constant/' "$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_module.elisa" > "$WORK/wrong-qualified.elisa"
cat >> "$WORK/wrong-qualified.elisa" <<'ELISA'
module Other:
    public:
        struct Constant:
            value: i32
ELISA
for compiler in "$STAGE0" "$STAGE1"; do
    mode=semantic
    [[ "$compiler" == "$STAGE0" ]] || mode=check
    if "$compiler" -emit "$mode" "$WORK/wrong-receiver.elisa" > "$WORK/wrong-receiver.log" 2>&1; then
        echo "$compiler accepted a package for the wrong nominal receiver" >&2
        exit 1
    fi
    grep -Eq 'Fixed has no concrete implementation of Library\.Reader|type "Fixed" does not satisfy required interface fact "Library::Reader"' "$WORK/wrong-receiver.log" || { cat "$WORK/wrong-receiver.log" >&2; exit 1; }
    if "$compiler" -emit "$mode" "$WORK/wrong-qualified.elisa" > "$WORK/wrong-qualified.log" 2>&1; then
        echo "$compiler applied a qualified implementation to another module's type" >&2
        exit 1
    fi
    grep -Eq 'Constant has no concrete implementation of Reader|type "Constant" does not satisfy required interface fact "Reader"' "$WORK/wrong-qualified.log" || { cat "$WORK/wrong-qualified.log" >&2; exit 1; }
    private_protocol="$ROOT/test/repro/modules_and_visibility/imports_and_aliases/private_dynamic_protocol.elisa"
    if "$compiler" -emit "$mode" "$private_protocol" > "$WORK/private-protocol.log" 2>&1; then
        echo "$compiler accepted a private protocol outside its module" >&2
        exit 1
    fi
    [[ "$(grep -Fc '"Library.Reader" is private to module "Library"' "$WORK/private-protocol.log")" -ge 3 ]] || { cat "$WORK/private-protocol.log" >&2; exit 1; }
done
# A dynamic method's implementation may install a handler for its declared
# effect. Both compilers must reject the same implementation under a narrower row.
handler_fixture="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_method_handler.elisa"
sed '/^protocol Reader:/{n;s/ can\[Adjust\]//;}' "$handler_fixture" > "$WORK/underdeclared-effect.elisa"
for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -o "$WORK/effect.o" "$WORK/underdeclared-effect.elisa" > "$WORK/effect.log" 2>&1; then
        echo "$compiler accepted an effect outside its protocol method's row" >&2
        exit 1
    fi
    grep -q 'uses capability .* not granted by the protocol' "$WORK/effect.log" || { cat "$WORK/effect.log" >&2; exit 1; }
done
# Inferred packages and their aliases retain the receiver's backing region.
region_fixture="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_region.elisa"
for binding in factory forward alias direct; do
    case "$binding" in
        factory) sed '/reader = original/d; s/original = make/reader = make/' "$region_fixture" ;;
        forward) sed '/reader = original/d; s/original = make/reader = forward/' "$region_fixture" ;;
        alias) cat "$region_fixture" ;;
        direct) sed '/original = make/c\
    fixed: Fixed& @scratch = new[scratch] Fixed{value: 42}
s/reader = original/reader = dyn Reader(fixed)/' "$region_fixture" ;;
    esac | sed '/result = reader.read()/d; s/result ==/reader.read() ==/' > "$WORK/$binding.elisa"
    for compiler in "$STAGE0" "$STAGE1"; do
        if "$compiler" -emit obj -o "$WORK/late.o" "$WORK/$binding.elisa" > "$WORK/late.log" 2>&1; then
            echo "$compiler accepted $binding protocol use after region destruction" >&2
            exit 1
        fi
        grep -q 'region dependency facts were invalidated' "$WORK/late.log" || { cat "$WORK/late.log" >&2; exit 1; }
    done
done
# Returning a borrowed receiver requires storage that survives the factory.
sed '/^def make/,$d' "$region_fixture" > "$WORK/local_receiver.elisa"
cat >> "$WORK/local_receiver.elisa" <<'ELISA'
def make(value: i64) -> dyn Reader can[Memory.Allocate, Abort.Panic]:
    region local(1024)
    fixed: Fixed& @local = new[local] Fixed{value: value}
    dyn Reader(fixed)
ELISA
for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -o "$WORK/local.o" "$WORK/local_receiver.elisa" > "$WORK/local.log" 2>&1; then
        echo "$compiler accepted a protocol borrowing a factory-local receiver" >&2
        exit 1
    fi
    grep -q 'region dependency facts include local region' "$WORK/local.log" || { cat "$WORK/local.log" >&2; exit 1; }
done
owned_region_fixture="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_owned_region.elisa"
for binding in destroyed local unannotated existing; do
    case "$binding" in
        destroyed)
            sed '/destroy scratch/d; /result = consume/i\
    destroy scratch
' "$owned_region_fixture" > "$WORK/$binding.elisa"
            expected='region dependency facts were invalidated' ;;
        local)
            sed '/^def consume/,$d; s/def make\[@r\](owner: i64& @r, value: i64) -> owned dyn Reader @r/def make(value: i64) -> owned dyn Reader/; /dyn Reader(move new/i\
    region r(1024)
' "$owned_region_fixture" > "$WORK/$binding.elisa"
            expected='region dependency facts include local region' ;;
        unannotated)
            sed 's/owned dyn Reader @r/owned dyn Reader/' "$owned_region_fixture" > "$WORK/$binding.elisa"
            expected='function-local storage|annotate the return type' ;;
        existing)
            sed '/dyn Reader(move new/c\
    fixed: Fixed& @r = new[r] Fixed{value: value}\
    dyn Reader(move fixed)
' "$owned_region_fixture" > "$WORK/$binding.elisa"
            expected='requires .*plain record|does not satisfy required interface fact' ;;
    esac
    for compiler in "$STAGE0" "$STAGE1"; do
        if "$compiler" -emit obj -o "$WORK/bad-owned-region.o" "$WORK/$binding.elisa" > "$WORK/bad-owned-region.log" 2>&1; then
            echo "$compiler accepted invalid owned receiver case $binding" >&2
            exit 1
        fi
        grep -Eq "$expected" "$WORK/bad-owned-region.log" || { cat "$WORK/bad-owned-region.log" >&2; exit 1; }
    done
done
# Sample the same native call site across both the continue and normal edges.
# Allow small alignment differences but reject per-iteration stack growth.
cat > "$WORK/stack.c" <<'C'
#include <stdint.h>
#include <stdlib.h>
void sample_stack(void) {
    static uintptr_t low = UINTPTR_MAX, high = 0;
    static unsigned visits;
    uintptr_t here = (uintptr_t)&here;
    if (visits++ % 8192 == 0) low = high = here;
    if (here < low) low = here;
    if (here > high) high = here;
    if (high - low > 4096) abort();
}
C
sed '/^def total(/,$d' "$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_hidden.elisa" > "$WORK/stack.elisa"
cat >> "$WORK/stack.elisa" <<'ELISA'
extern sample_stack() -> void

# Two accumulators share their initial state, then advance at different rates.
# Check both results and the original input for accidental aliasing.
def repeat_advance(expert: dyn Expert) -> i32 can[Unsafe.RawExtern]:
    catch expert.start():
        initial:
            state =
                for index in 0..<8192 |current = initial, other = initial| -> (current, other):
                    sample_stack()
                    current <- expert.advance(current)
                    other <- expert.advance(other)
                    other <- expert.advance(other)
            first, second = state
            catch expert.read(first):
                result:
                    catch expert.read(second):
                        doubled:
                            catch expert.read(initial):
                                original: result + doubled + original
                                Failure.Empty: -3
                        Failure.Empty: -4
                Failure.Empty: -1
        Failure.Empty: -2

def repeat_start(expert: dyn Expert) -> i32 can[Unsafe.RawExtern]:
    for index in 0..<8192 |sum: i32 = 0| -> sum:
        current: i32 =
            catch expert.start():
                state:
                    catch expert.read(expert.advance(state)):
                        result: result
                        Failure.Empty: -1
                Failure.Empty: -2
        sample_stack()
        sum <- sum + current

def repeat_read(expert: dyn Expert) -> i32 can[Unsafe.RawExtern]:
    catch expert.start():
        state:
            for index in 0..<8192 |sum: i32 = 0| -> sum:
                current: i32 =
                    catch expert.read(state):
                        result: result
                        Failure.Empty: -1
                sample_stack()
                sum <- sum + current
        Failure.Empty: -2

def total(experts: darray[dyn Expert]&) -> i32 can[Unsafe.RawExtern]:
    for expert in experts |sum: i32 = 0| -> sum:
        current: i32 =
            catch expert.start():
                state:
                    catch expert.read(expert.advance(state)):
                        result: result
                        Failure.Empty: -1
                Failure.Empty: -2
        sample_stack()
        continue if current == 6
        sum <- sum + current

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.RawExtern]:
    small = Small{value: 3}
    large = Large{value: 9}
    experts: mutable darray[dyn Expert] = []
    for index in 0..<4096 |experts|:
        experts.push(dyn Expert(&small))
        experts.push(dyn Expert(&large))
    unavailable = Small{value: -1}
    empty = Small{value: 0}
    return 6 if repeat_start(dyn Expert(&unavailable)) != -16384
    return 5 if repeat_start(dyn Expert(&empty)) != -8192
    return 4 if repeat_start(dyn Expert(&large)) != 188416
    return 3 if repeat_advance(dyn Expert(&large)) != 221226
    return 2 if repeat_read(dyn Expert(&large)) != 114688
    0 if total(experts) == 94208 else 1
ELISA
for compiler in "$STAGE0" "$STAGE1"; do
    for opt in -O0 -O2; do
        "$compiler" "$opt" -emit obj -o "$WORK/stack.o" "$WORK/stack.elisa"
        clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/stack" "$WORK/stack.o" "$WORK/stack.c" "$WORK/hooks.o" "$runtime"
        "$WORK/stack"
        printf 'bounded protocol stack %s %s PASS\n' "$compiler" "$opt"
    done
done
# A separately compiled consumer has no concrete impl to copy a signature
# from. Its method-table ABI must match the producer across compiler stages.
cat > "$WORK/api.elisa" <<'ELISA'
error Failure:
    Disabled
protocol Counter:
    type State
    def start(self: Self&) -> State
    def check(self: Self&, enabled: bool) -> State error[Failure]
    def advance(self: Self&, previous: State, enabled: bool) -> State
struct Count:
    value: i32
ELISA
cat > "$WORK/client.elisa" <<'ELISA'
include "./api.elisa"
def run(enabled: bool, counter: dyn Counter[Count]) -> Count:
    previous = counter.start()
    accepted: i32 =
        catch counter.check(true):
            result: result.value
            Failure.Disabled: -1
    refused: i32 =
        catch counter.check(false):
            result: result.value
            Failure.Disabled: -1
    return Count{value: 0} if accepted != 40 or refused != -1
    counter.advance(enabled: enabled, previous: previous)
ELISA
cat > "$WORK/provider.elisa" <<'ELISA'
include "./api.elisa"
struct Step:
    amount: i32
impl Counter for Step:
    type State = Count
    def start(self: Self&) -> Count:
        Count{value: 2}
    def check(self: Self&, enabled: bool) -> Count error[Failure]:
        raise Failure.Disabled if not enabled
        Count{value: self.amount}
    def advance(self: Self&, state: Count, active: bool) -> Count:
        Count{value: state.value + self.amount if active else 0}
extern run(enabled: bool, counter: dyn Counter[Count]) -> Count
def main() -> i32 can[Unsafe.RawExtern]:
    step = Step{amount: 40}
    result = run(counter: dyn Counter(&step), enabled: true)
    0 if result.value == 42 else 1
ELISA
# Step and Count have the same layout but different nominal identities.
sed 's/counter: dyn Counter\[Count\]/counter: dyn Counter[Step]/' \
    "$WORK/provider.elisa" > "$WORK/crossed.elisa"
# Compile the consumer without either implementation. Reuse the native
# fixture so all four combinations check identical values and error paths.
hidden="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_hidden.elisa"
awk '
    /^struct Small:/ { implementation = 1 }
    /^def run[(]/ { implementation = 0 }
    /^def main[(]/ { exit }
    !implementation
' "$hidden" > "$WORK/hidden-client.elisa"
awk '
    /^def run[(]/ { sub(/:$/, ""); print "extern " substr($0, 5); consumer = 1 }
    /^def main[(]/ { consumer = 0; sub(/can\[/, "can[Unsafe.RawExtern, ") }
    !consumer
' "$hidden" > "$WORK/hidden-provider.elisa"
sed -e 's/expert: dyn Expert)/expert: dyn Expert, other: dyn Expert)/' \
    -e 's/expert.advance(state)/other.advance(state)/;s/expert.read(next_state if advance else state)/other.read(next_state)/' \
    "$WORK/hidden-client.elisa" > "$WORK/hidden-crossed.elisa"
# Carry an inferred associated type through a loop and its yielded value.
# Cross the receiver inside the loop and after the yield independently.
awk '
    /next_state = expert.advance[(]state[)]/ {
        print "            next_state ="
        print "                for index in 0..<1 |current = state| -> current:"
        print "                    current <- expert.advance(current)"
        next
    }
    { print }
' "$WORK/hidden-client.elisa" > "$WORK/hidden-client-loop.elisa"
sed -e 's/expert: dyn Expert)/expert: dyn Expert, other: dyn Expert)/' \
    -e 's/expert.advance(current)/other.advance(current)/' \
    "$WORK/hidden-client-loop.elisa" > "$WORK/hidden-crossed-loop.elisa"
sed -e 's/expert: dyn Expert)/expert: dyn Expert, other: dyn Expert)/' \
    -e 's/next_state if advance else state/other.advance(next_state)/' \
    "$WORK/hidden-client-loop.elisa" > "$WORK/hidden-crossed-yield.elisa"
# Preserve each projection through a tuple-valued loop and constant indexing.
sed -e 's/| -> current:/| -> (current, state):/' \
    -e 's/next_state if advance else state/next_state[0] if advance else next_state[1]/' \
    "$WORK/hidden-client-loop.elisa" > "$WORK/hidden-client-index.elisa"
sed -e 's/expert: dyn Expert)/expert: dyn Expert, other: dyn Expert)/' \
    -e 's/next_state\[0\] if advance else next_state\[1\]/other.advance(next_state[0])/' \
    "$WORK/hidden-client-index.elisa" > "$WORK/hidden-crossed-index.elisa"
# Open a package through an immutable local. A rebindable receiver cannot
# establish a stable identity for its hidden state.
sed 's/def run(advance: bool, expert: dyn Expert) -> i32:/def run(advance: bool, item: dyn Expert) -> i32:\
    expert = item/' "$WORK/hidden-client.elisa" > "$WORK/hidden-client-local.elisa"
sed 's/expert = item/expert: mutable dyn Expert = item/' "$WORK/hidden-client-local.elisa" > "$WORK/unstable.elisa"
# Exercise the expression form separately. A statement catch lowers to
# a match, while a catch on the right of a binding retains its own AST node.
protocol_catch_expression() {
    awk '
        /^    catch / { print "    answer: i32 ="; body = 1 }
        { print (body && NF ? "    " : "") $0 }
        END { if (!body) exit 1; print "    answer" }
    ' "$1"
}
for variant in hidden-client hidden-crossed; do
    awk '
        /^    catch expert.start[(][)]:/ {
            print "    pending = expert.start()"
            print "    forwarded = pending"
            print "    catch forwarded:"
            next
        }
        { print }
    ' "$WORK/$variant.elisa" > "$WORK/$variant-stored.elisa"
    protocol_catch_expression "$WORK/$variant.elisa" > "$WORK/$variant-expression.elisa"
done
# Leave just the outer catch incomplete. Exercise the error family
# through both a direct call and a stored value, in both catch forms.
for source in hidden-client hidden-client-stored; do
    awk '
        { print }
        /^    Empty$/ { print "    Unavailable" }
        /^                Failure.Empty: -1$/ { print "                Failure.Unavailable: -3" }
    ' "$WORK/$source.elisa" > "$WORK/missing-$source.elisa"
    protocol_catch_expression "$WORK/missing-$source.elisa" > "$WORK/missing-$source-expression.elisa"
done
# Neither passing the result directly nor naming it first opens the union.
for variant in direct local; do
    sed '/^    catch expert.start/,$d' "$WORK/hidden-client.elisa" > "$WORK/unhandled-$variant.elisa"
    if [[ "$variant" == direct ]]; then
        echo '    next_state = expert.advance(expert.start())'
    else
        echo '    state = expert.start()'
        echo '    next_state = expert.advance(state)'
    fi >> "$WORK/unhandled-$variant.elisa"
    echo '    0' >> "$WORK/unhandled-$variant.elisa"
done
# A catch-all uses a typed error binder. A bare variant names one error.
sed 's/Failure.Empty: -2/error problem: -2/' "$WORK/hidden-client-stored.elisa" > "$WORK/hidden-client-all.elisa"
sed 's/Failure.Empty: -2/Empty: -2/' "$WORK/hidden-client-stored.elisa" > "$WORK/hidden-client-short.elisa"
protocol_catch_expression "$WORK/hidden-client-short.elisa" > "$WORK/hidden-client-short-expression.elisa"
sed 's/Failure.Empty: -2/_: -2/' "$WORK/hidden-client-stored.elisa" > "$WORK/wildcard.elisa"
# Propagate a failure opening the state separately from a read failure.
# The consumer has no declaration for either concrete state representation.
sed '/^def run(/,$d' "$WORK/hidden-client.elisa" > "$WORK/hidden-client-try.elisa"
cat >> "$WORK/hidden-client-try.elisa" <<'ELISA'
def evaluate(advance: bool, expert: dyn Expert) -> i32 error[Failure]:
    state = try expert.start()
    next_state = expert.advance(state)
    catch expert.read(next_state if advance else state):
        result: result
        Failure.Empty: -1

def run(advance: bool, expert: dyn Expert) -> i32:
    catch evaluate(advance, expert):
        result: result
        Failure.Empty: -2
ELISA
sed 's/state = try expert.start()/pending = expert.start()\
    state = try pending/' "$WORK/hidden-client-try.elisa" > "$WORK/hidden-client-try-local.elisa"
sed -e '/^def run(/,$d' -e 's/def evaluate(.* error\[Failure\]:/def run(advance: bool, expert: dyn Expert) -> i32:/' \
    -e 's/state = try expert.start()/state = try expert.start() else return -2/' \
    "$WORK/hidden-client-try.elisa" > "$WORK/hidden-client-try-early.elisa"
# Return-position try must forward the read error while an early recovery
# handles a failure of start. Keep the two outcomes distinguishable.
sed -e 's/state = try expert.start()/state = try expert.start() else return -2/' \
    -e '/^    catch expert.read/,/^        Failure.Empty: -1/c\
    try expert.read(next_state if advance else state)' \
    -e 's/^        Failure.Empty: -2$/        Failure.Empty: -1/' \
    "$WORK/hidden-client-try.elisa" > "$WORK/hidden-client-try-tail.elisa"
# Exercise a nested try before any other call can handle the same error.
sed '/^    state = try expert.start()/d; s/next_state = expert.advance(state)/next_state = expert.advance(try expert.start())\
    state = try expert.start()/' "$WORK/hidden-client-try.elisa" > "$WORK/hidden-client-try-inline.elisa"
sed 's/next_state = expert.advance(try expert.start())/pending = expert.start()\
    next_state = expert.advance(try pending)/' "$WORK/hidden-client-try-inline.elisa" > "$WORK/hidden-client-try-inline-local.elisa"
for mode in try try-local try-early try-tail try-inline try-inline-local; do
    awk '
        /^def / && ++functions == 2 { exit }
        { sub(/expert: dyn Expert[)]/, "expert: dyn Expert, other: dyn Expert)")
          sub(/expert[.]advance[(]/, "other.advance("); print }
    ' "$WORK/hidden-client-$mode.elisa" > "$WORK/hidden-crossed-$mode.elisa"
done
# Only the packing unit knows Tracked and its destructor. The consumer
# must dispatch through the package and release it before returning.
owned="$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_owned.elisa"
awk '
    /^struct Tracked:/ { implementation = 1 }
    /^def consume[(]/ { implementation = 0 }
    /^def transfer[(]/ { exit }
    !implementation
' "$owned" > "$WORK/owned-client.elisa"
awk '
    /^def choose[(]/ { sub(/:$/, ""); print "extern " substr($0, 5) }
    /^def consume[(]/ { sub(/:$/, ""); print "extern " substr($0, 5); consumer = 1 }
    /^def transfer[(]/ { consumer = 0; sub(/:$/, " can[Unsafe.RawExtern]:") }
    /^def select_reader[(]/ { sub(/:$/, " can[Unsafe.RawExtern]:") }
    /result = transfer/ { $0 = $0 " can Unsafe.RawExtern" }
    /^def main[(]/ { sub(/:$/, " can[Unsafe.RawExtern]:") }
    !consumer
' "$owned" > "$WORK/owned-provider.elisa"
sed 's/extern consume(reader: owned dyn/extern consume(reader: dyn/' \
    "$WORK/owned-provider.elisa" > "$WORK/owned-as-borrowed.elisa"
sed 's/reader = dyn Reader(move tracked)/reader = dyn Reader(\&tracked)/' \
    "$WORK/owned-provider.elisa" > "$WORK/borrowed-as-owned.elisa"
sed 's/def __drop__(self: Tracked) -> void:/def __drop__(self: Tracked) -> void can[Console]:/' \
    "$owned" > "$WORK/owned-effect.elisa"
# No declared effect list. The destructor acquires its permission through
# the helper, so checking the declaration alone would let this through.
awk '
    /^protocol Reader:/ {
        print "global mutable trace: i64 = 0"
        print "def record(mark: i64) -> void:"
        print "    can Global{Read,Write}:"
        print "        trace <- trace * 10 + mark"
    }
    /self.log\[0\] <-/ { print "    record(self.mark)"; next }
    { print }
' "$owned" > "$WORK/inferred-effect.elisa"
# Without its destructor, Tracked still contains a reference and cannot
# use the plain-record cleanup path.
awk '/^def __drop__/ { skip = 1 } /^impl Reader for Tracked/ { skip = 0 } !skip' \
    "$owned" > "$WORK/reference-record.elisa"
# Plain packages and bindings inferred from moves or calls are move-only.
for binding in next_reader returned plain; do
    awk -v binding="$binding" '{
        print
        if ($1 == binding && $2 == "=") print "    final_reader = move " binding
    }' "$owned" > "$WORK/$binding-reuse.elisa"
done
# A separately compiled result retains its move obligation and can
# originate in either input, even when the implementation is unavailable.
awk '{
    print
    if ($1 == "selected" && $2 == "=") print "    moved = move selected"
}' "$WORK/owned-provider.elisa" > "$WORK/selected-reuse.elisa"
sed '/^def select_reader/,$d' "$WORK/owned-provider.elisa" > "$WORK/choose-escape.elisa"
cat >> "$WORK/choose-escape.elisa" <<'ELISA'
def escape(log: mutable i64&, select: bool) -> owned dyn Reader can[Unsafe.RawExtern]:
    left = Tracked{log: log, mark: 2}
    right = Tracked{log: log, mark: 5}
    first = dyn Reader(move left)
    second = dyn Reader(move right)
    choose(move first, move second, select)
ELISA
# The same forwarding functions cannot extend the life of a local pack.
for helper in forward relay; do
    sed '/^def transfer/,$d' "$owned" > "$WORK/$helper-escape.elisa"
    cat >> "$WORK/$helper-escape.elisa" <<ELISA
def escape(tracked: Tracked) -> owned dyn Reader:
    reader = dyn Reader(move tracked)
    $helper(move reader)
ELISA
done
# Assignments must preserve both owners even when the ABI represents
# both states as pointers. Change one operation in the passing fixture.
sed 's/current <- ordered\[0\]/current <- ordered[1]/' "$hidden" > "$WORK/state-index.elisa"
sed 's/else (pair\[0\], pair\[1\])/else (pair[1], pair[0])/' "$hidden" > "$WORK/state-branch.elisa"
sed 's/states <- .*/states <- (right_state, left_state)/' "$hidden" > "$WORK/state-swap.elisa"
# Compile the method tables and concrete handler bodies in the provider.
# The client sees only the protocol and an extern that returns the package.
sed '/^def consume/,$d' "$handler_fixture" > "$WORK/effect-provider.elisa"
cat >> "$WORK/effect-provider.elisa" <<'ELISA'
def choose_reader(fixed: Fixed&, offset: Offset&, use_offset: bool) -> dyn Reader:
    dyn Reader(offset) if use_offset else dyn Reader(fixed)
ELISA
{
    sed '/^handler static AddTwenty/,$d; s/AddTen/ClientAdjust/g' "$handler_fixture"
    cat <<'ELISA'
protocol Reader:
    def read(self: Self&) -> i64 can[Adjust]

struct Fixed:
    value: i64

struct Offset:
    value: i64

extern choose_reader(fixed: Fixed&, offset: Offset&, use_offset: bool) -> dyn Reader

ELISA
    sed -n '/^def consume/,$p' "$handler_fixture" |
        sed 's/reader = dyn Reader(\&offset) if use_offset else dyn Reader(\&fixed)/reader = choose_reader(\&fixed, \&offset, use_offset)/; s/AddTen/ClientAdjust/g'
} > "$WORK/effect-client.elisa"
compilers=("$STAGE0" "$STAGE1")
consumers=(client hidden-client hidden-client-loop hidden-client-index hidden-client-local hidden-client-expression hidden-client-stored hidden-client-all hidden-client-short hidden-client-short-expression
           hidden-client-try hidden-client-try-local hidden-client-try-early hidden-client-try-tail
           hidden-client-try-inline hidden-client-try-inline-local owned-client effect-client)
for stage in 0 1; do
    compiler=${compilers[$stage]}
    for variant in state-index state-branch state-swap; do
        if "$compiler" -O0 -emit obj -o "$WORK/$variant.o" "$WORK/$variant.elisa" > "$WORK/$variant.log" 2>&1; then
            echo "FAIL: stage $stage accepted crossed state in $variant" >&2
            exit 1
        fi
        grep -Eq 'incompatible hidden state|left\.State.*right\.State|right\.State.*left\.State' "$WORK/$variant.log"
        printf '%s: stage%s rejected crossed state\n' "$variant" "$stage"
    done
    for optimization in O0 O2; do
        for unit in provider hidden-provider owned-provider effect-provider "${consumers[@]}"; do
            "$compiler" "-$optimization" -emit obj -o "$WORK/$unit-$stage-$optimization.o" "$(unit_source "$stage" "$WORK/$unit.elisa")"
        done
    done
    for binding in next_reader returned plain selected; do
        if "$compiler" -O0 -emit obj -o "$WORK/reuse.o" "$WORK/$binding-reuse.elisa" > "$WORK/reuse.log" 2>&1; then
            echo "FAIL: stage $stage allowed reuse of moved $binding" >&2
            exit 1
        fi
        grep -Eq "\"$binding\" cannot be used.*consumed" "$WORK/reuse.log"
    done
    for helper in forward relay choose; do
        if "$compiler" -O0 -emit obj -o "$WORK/escape.o" "$WORK/$helper-escape.elisa" > "$WORK/escape.log" 2>&1; then
            echo "FAIL: stage $stage let $helper return a package backed by local storage" >&2
            exit 1
        fi
        grep -Fq 'function-local storage' "$WORK/escape.log"
    done
    if "$compiler" -O0 -emit obj -o "$WORK/reference-record.o" "$WORK/reference-record.elisa" > "$WORK/reference-record.log" 2>&1; then
        echo "FAIL: stage $stage treated a borrowed field as plain data" >&2
        exit 1
    fi
    grep -Fq 'requires a plain record' "$WORK/reference-record.log"
    for effect in owned-effect inferred-effect; do
        if "$compiler" -O0 -emit obj -o "$WORK/$effect.o" "$WORK/$effect.elisa" > "$WORK/$effect.log" 2>&1; then
            echo "FAIL: stage $stage erased the destructor permission in $effect" >&2
            exit 1
        fi
        grep -Fq 'owned protocol requires an effect-free destructor' "$WORK/$effect.log"
    done
    for mismatch in owned-as-borrowed borrowed-as-owned; do
        if "$compiler" -O0 -emit obj -o "$WORK/$mismatch.o" "$WORK/$mismatch.elisa" > "$WORK/$mismatch.log" 2>&1; then
            echo "FAIL: stage $stage accepted $mismatch across an extern declaration" >&2
            exit 1
        fi
        grep -Eq 'argument 1 to "consume" expects (owned )?dyn Reader, got (owned )?dyn Reader' "$WORK/$mismatch.log"
    done
    if "$compiler" -O0 -emit obj -o "$WORK/unstable.o" "$WORK/unstable.elisa" > "$WORK/unstable.log" 2>&1; then
        echo "FAIL: stage $stage opened a mutable existential binding" >&2
        exit 1
    fi
    grep -Fq 'immutable dyn Expert binding' "$WORK/unstable.log"
    if "$compiler" -O0 -emit obj -o "$WORK/wildcard.o" "$WORK/wildcard.elisa" > "$WORK/wildcard.log" 2>&1; then
        echo "FAIL: stage $stage accepted _ as a dynamic error handler" >&2
        exit 1
    fi
    grep -Fq 'catch arm "_" does not match' "$WORK/wildcard.log"
    for source in "$WORK"/missing-*.elisa; do
        if "$compiler" -O0 -emit obj -o "$WORK/missing.o" "$source" > "$WORK/missing.log" 2>&1; then
            echo "FAIL: stage $stage accepted incomplete catch in $source" >&2
            exit 1
        fi
        grep -Fq 'missing Failure.Unavailable' "$WORK/missing.log"
    done
    for variant in hidden-crossed hidden-crossed-loop hidden-crossed-index hidden-crossed-yield hidden-crossed-expression hidden-crossed-stored hidden-crossed-try hidden-crossed-try-local hidden-crossed-try-early hidden-crossed-try-tail hidden-crossed-try-inline hidden-crossed-try-inline-local unhandled-direct unhandled-local; do
        if "$compiler" -O0 -emit obj -o "$WORK/$variant.o" "$WORK/$variant.elisa" > "$WORK/$variant.log" 2>&1; then
            echo "FAIL: stage $stage accepted an incompatible state in $variant" >&2
            exit 1
        fi
        grep -Eq 'advance.*expects .*State.*got' "$WORK/$variant.log"
    done
    if "$compiler" -O0 -emit obj -o "$WORK/crossed.o" "$WORK/crossed.elisa" > "$WORK/crossed.log" 2>&1; then
        echo 'FAIL: crossed associated types accepted at extern boundary' >&2
        exit 1
    fi
    grep -Eq 'expects .*Step.*got .*Count' "$WORK/crossed.log"
done
for optimization in O0 O2; do
    for provider in 0 1; do
        for client in 0 1; do
            for consumer in "${consumers[@]}"; do
                prefix=${consumer%%client*}
                clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/separate" \
                    "$WORK/${prefix}provider-$provider-$optimization.o" \
                    "$WORK/$consumer-$client-$optimization.o" "$WORK/hooks.o" "$runtime"
                "$WORK/separate"
                echo "separate protocol at $optimization, ${prefix}provider $provider, $consumer $client: PASS"
            done
        done
    done
done

# The provider creates the table without seeing the caller's captured
# handler. Both compiler stages must agree on how to pass it to the slot.
cat > "$WORK/caller-handler-provider.elisa" <<'ELISA'
effect Adjust:
    def scale(value: i64) -> i64
    def apply(value: i64) -> i64

protocol Reader:
    def read(self: Self&) -> i64 can[Adjust]

struct Fixed:
    value: i64

impl Reader for Fixed:
    def read(self: Self&) -> i64 can[Adjust]:
        Adjust.apply(Adjust.scale(self.value))

struct Offset:
    value: i64

impl Reader for Offset:
    def read(self: Self&) -> i64:
        self.value

def select_effect_reader(fixed: Fixed&, offset: Offset&, use_offset: bool) -> dyn Reader:
    dyn Reader(offset) if use_offset else dyn Reader(fixed)
ELISA
cat > "$WORK/caller-handler-client.elisa" <<'ELISA'
effect Adjust:
    def apply(value: i64) -> i64
    def scale(value: i64) -> i64

handler static ClientAdjust(amount: i64) for Adjust:
    def apply(value: i64) -> i64:
        resume value + amount
    def scale(value: i64) -> i64:
        resume value * 2

protocol Reader:
    def read(self: Self&) -> i64 can[Adjust]

struct Fixed:
    value: i64

struct Offset:
    value: i64

extern select_effect_reader(fixed: Fixed&, offset: Offset&, use_offset: bool) -> dyn Reader

def consume(reader: dyn Reader) -> i64 can[Adjust]:
    reader.read() can Adjust

def run(use_offset: bool) -> i64 can[Adjust]:
    fixed = Fixed{value: 32}
    offset = Offset{value: 32}
    reader = select_effect_reader(&fixed, &offset, use_offset)
    can Adjust with ClientAdjust(10):
        return consume(reader)

def main() -> i32:
    can Adjust with ClientAdjust(10):
        return 0 if run(false) == 74 and run(true) == 32 else 1
ELISA
# Exercise the same separately compiled callbacks through the associated-state
# adapter. The two providers deliberately return different concrete widths,
# and the handler receives the borrowed provider object.
mkdir "$WORK/plain-callback" "$WORK/hidden-callback"
mv "$WORK/caller-handler-provider.elisa" "$WORK/plain-callback/provider.elisa"
mv "$WORK/caller-handler-client.elisa" "$WORK/plain-callback/client.elisa"
python3 - "$WORK/plain-callback" "$WORK/hidden-callback" <<'PYTHON'
from pathlib import Path
import sys

plain, hidden = map(Path, sys.argv[1:])
protocol = "protocol Reader:\n    def read(self: Self&) -> i64 can[Adjust]"
hidden_protocol = (
    "protocol Reader:\n"
    "    type State\n"
    "    def read(self: Self&) -> State can[Adjust]\n"
    "    def unpack(self: Self&, state: State) -> i64"
)
provider = (plain / "provider.elisa").read_text().replace(protocol, hidden_protocol)
provider = provider.replace("def scale(value: i64)", "def scale(fixed: Fixed&)")
provider = provider.replace("impl Reader for Fixed:\n", "impl Reader for Fixed:\n    type State = i64\n")
provider = provider.replace(
    "        Adjust.apply(Adjust.scale(self.value))",
    "        Adjust.apply(Adjust.scale(self))\n    def unpack(self: Self&, state: i64) -> i64:\n        state",
)
provider = provider.replace(
    "impl Reader for Offset:\n    def read(self: Self&) -> i64:\n        self.value",
    "impl Reader for Offset:\n    type State = i32\n"
    "    def read(self: Self&) -> i32:\n        self.value.i32()\n"
    "    def unpack(self: Self&, state: i32) -> i64:\n        state.i64()",
)
client = (plain / "client.elisa").read_text().replace(protocol, hidden_protocol)
client = client.replace("def scale(value: i64)", "def scale(fixed: Fixed&)")
client = client.replace("resume value * 2", "resume fixed.value * 2")
client = client.replace("    reader.read() can Adjust", "    reader.unpack(reader.read() can Adjust)")
(hidden / "provider.elisa").write_text(provider)
(hidden / "client.elisa").write_text(client)
PYTHON

# A suspended effect operation hands over a closure. On x86-64 the two compilers mark closures
# in different bits, so there only objects of one compiler belong together.
mixed_closures=1
if [[ "$(uname -m)" == x86_64 ]]; then
    mixed_closures=0
    echo "separate effect callbacks: on x86-64 only objects of the same compiler are linked together"
fi

check_separate_effect_callbacks() {
    local source_dir="$1"
    local provider_symbol="${2:-select_effect_reader}"
    for stage in 0 1; do
        compiler="$STAGE0"
        [[ "$stage" == 0 ]] || compiler="$STAGE1"
        for optimization in O0 O2; do
            "$compiler" -emit obj "-$optimization" -o "$WORK/caller-handler-provider-$stage-$optimization.o" "$(unit_source "$stage" "$source_dir/provider.elisa")"
            if ! nm "$WORK/caller-handler-provider-$stage-$optimization.o" | grep -E "[[:space:]]T[[:space:]]+_?${provider_symbol}\$" > /dev/null; then
                echo "stage$stage provider at $optimization is missing $provider_symbol" >&2
                exit 1
            fi
            "$compiler" -emit obj "-$optimization" -o "$WORK/caller-handler-client-$stage-$optimization.o" "$(unit_source "$stage" "$source_dir/client.elisa")"
        done
    done
    for provider in 0 1; do
        for client in 0 1; do
            [[ "$mixed_closures" == 1 || "$provider" == "$client" ]] || continue
            for provider_optimization in O0 O2; do
                for client_optimization in O0 O2; do
                    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/caller-handler" \
                        "$WORK/caller-handler-provider-$provider-$provider_optimization.o" \
                        "$WORK/caller-handler-client-$client-$client_optimization.o" "$WORK/hooks.o" "$runtime"
                    if ! "$WORK/caller-handler"; then
                        echo "$(basename "$source_dir"): provider stage$provider $provider_optimization and client stage$client $client_optimization failed" >&2
                        exit 1
                    fi
                done
            done
        done
    done
}
check_separate_effect_callbacks "$WORK/plain-callback"
check_separate_effect_callbacks "$WORK/hidden-callback"
generic_effect_fixture="$ROOT/test/parity/fixtures/generic_protocol_effects"
check_separate_effect_callbacks "$generic_effect_fixture"
check_separate_effect_callbacks "$ROOT/test/parity/fixtures/resumable_protocol" main
check_separate_effect_callbacks "$ROOT/test/parity/fixtures/resumable_hidden_protocol" main
check_separate_effect_callbacks "$ROOT/test/parity/fixtures/resumable_protocol_collection" main
check_separate_effect_callbacks "$ROOT/test/parity/fixtures/resumable_protocol_views" main

associated_view_fixtures="$ROOT/test/parity/fixtures/associated_protocol_views"
check_separate_effect_callbacks "$associated_view_fixtures" main
for compiler in "$STAGE0" "$STAGE1"; do
    for optimization in O0 O2; do
        "$compiler" "-$optimization" -emit obj -o "$WORK/local_handler.o" "$generic_effect_fixture/local_handler.elisa"
        clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/local_handler" "$WORK/local_handler.o" "$runtime"
        "$WORK/local_handler"
        if "$compiler" "-$optimization" -emit obj -o "$WORK/wrong_scope.o" "$generic_effect_fixture/wrong_scope.elisa" >"$WORK/wrong_scope.log" 2>&1; then
            echo "A permission included an effect from an unrelated module" >&2
            exit 1
        fi
        test ! -e "$WORK/wrong_scope.o"
        grep -Fq 'includes unknown family' "$WORK/wrong_scope.log"
        output="$WORK/indexed_missing_argument-$optimization.o"
        result=0
        "$compiler" "-$optimization" -emit obj -o "$output" "$associated_view_fixtures/indexed_missing_argument.elisa" >"$WORK/indexed.log" 2>&1 || result=$?
        test "$result" = 1
        test ! -e "$output"
        grep -Fq 'expects 2 arguments, got 1' "$WORK/indexed.log"
        rejected="$WORK/rejected-associated-view-$optimization.o"
        if "$compiler" "-$optimization" -emit obj -o "$rejected" "$associated_view_fixtures/wrong-client.elisa" >"$WORK/associated-view.log" 2>&1; then
            echo 'FAIL: separately compiled caller accepted a mismatched associated view element' >&2
            exit 1
        fi
        test ! -e "$rejected"
        grep -Eq 'argument 1 .*expects view\[u8\], got view\[u16\]' "$WORK/associated-view.log"
        for fixture in generic writable inferred_writable qualified indexed_call local_slice; do
            "$compiler" "-$optimization" -emit obj -o "$WORK/associated-view.o" "$associated_view_fixtures/$fixture.elisa"
            clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/associated-view" "$WORK/associated-view.o" "$runtime"
            "$WORK/associated-view"
        done
        # Remove write authority at the dynamic call while preserving the associated binding.
        sed 's/def put(writer: dyn Writer\[u8\], output: mutable view\[u8\]/def put(writer: dyn Writer[u8], output: view[u8]/' "$associated_view_fixtures/writable.elisa" >"$WORK/readonly-associated-view.elisa"
        rejected="$WORK/rejected-readonly-associated-view-$optimization.o"
        if "$compiler" "-$optimization" -emit obj -o "$rejected" "$WORK/readonly-associated-view.elisa" >"$WORK/associated-view.log" 2>&1; then
            echo 'FAIL: dynamic method accepted a read-only associated view as writable' >&2
            exit 1
        fi
        test ! -e "$rejected"
        grep -Eq 'argument 1 .*expects mutable view\[u8\], got view\[u8\]' "$WORK/associated-view.log"
    done
done
echo 'associated borrowed-view argument types: PASS'


# A caller can trust the view lifetime contract even when the provider is compiled alone.
retention_fixtures="$ROOT/test/parity/fixtures/resumable_protocol_views/retention"
for compiler in "$STAGE0" "$STAGE1"; do
    for optimization in O0 O2; do
        for provider in provider provider-callback provider-same-method provider-qualified provider-block; do
            rejected="$WORK/rejected-$optimization-$provider.o"
            if "$compiler" "-$optimization" -emit obj -o "$rejected" "$retention_fixtures/$provider.elisa" >"$WORK/retention.log" 2>&1; then
                echo "FAIL: $provider compiled with a borrowed view that outlives its call" >&2
                exit 1
            fi
            test ! -e "$rejected"
            grep -Eq 'protocol method .*may retain (a )?borrowed view argument' "$WORK/retention.log"
            if [[ "$provider" == provider-same-method ]]; then
                test "$(grep -Ec 'protocol method .*may retain (a )?borrowed view argument' "$WORK/retention.log")" -eq 1
            fi
        done
        "$compiler" "-$optimization" -emit obj -o "$WORK/local-wrapper.o" "$retention_fixtures/provider-local-wrapper.elisa"
        "$compiler" "-$optimization" -emit obj -o "$WORK/qualified-local.o" "$retention_fixtures/provider-qualified-local.elisa"
    done
done
echo 'separate borrowed-view provider lifetimes: PASS'

view_fixtures="$ROOT/test/parity/fixtures/resumable_protocol_views"
for compiler in "$STAGE0" "$STAGE1"; do
    for optimization in O0 O2; do
        for client in client-wrong-element client-escaping-continuation; do
            rejected="$WORK/rejected-$optimization-$client.o"
            if "$compiler" "-$optimization" -emit obj -o "$rejected" "$view_fixtures/$client.elisa" >"$WORK/borrowed-view-client.log" 2>&1; then
                echo "FAIL: $client compiled without satisfying the borrowed view contract" >&2
                exit 1
            fi
            test ! -e "$rejected"
            if [[ "$client" == client-wrong-element ]]; then
                grep -Eq 'argument 1 .*expects view\[u8\], got view\[u16\]' "$WORK/borrowed-view-client.log"
            else
                grep -Eq '"input".*continuation can outlive the installation' "$WORK/borrowed-view-client.log"
                grep -Eq '"output".*continuation can outlive the installation' "$WORK/borrowed-view-client.log"
            fi
        done
    done
done
echo 'separate borrowed-view caller contracts: PASS'


for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -O2 -o "$WORK/crossed-resumable.o" "$ROOT/test/parity/fixtures/resumable_hidden_protocol/crossed_state.elisa" >"$WORK/crossed-resumable.log" 2>&1; then
        echo "FAIL: $compiler accepted hidden state from another suspended receiver" >&2
        exit 1
    fi
    test ! -e "$WORK/crossed-resumable.o"
    grep -Eq 'other\.State, got .*reader\.State|incompatible hidden state' "$WORK/crossed-resumable.log"
done
for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -O0 -o "$WORK/missing-generic-callback.o" "$generic_effect_fixture/missing_instance.elisa" >"$WORK/missing-generic-callback.log" 2>&1; then
        echo "FAIL: $compiler used Adjust[i64] to satisfy the missing Adjust[i32] operation" >&2
        exit 1
    fi
    test ! -e "$WORK/missing-generic-callback.o"
done

# Compare direct packs with packages forwarded through locals. The second
# formal must receive a different receiver even when the package is copied.
sed '/^def main(/,$d' "$ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_exclusive.elisa" > "$WORK/counters.elisa"
cat >> "$WORK/counters.elisa" <<'ELISA'
def both(first: dyn Counter, second: dyn Counter) -> i32:
    update(first) + update(second)
ELISA
for form in separate repeated packed copied; do
    {
        echo 'include "./counters.elisa"'
        echo 'def example() -> i32:'
        echo '    cell: mutable Cell = Cell{value: 38}'
        case "$form" in
            separate)
                echo '    other: mutable Cell = Cell{value: 12}'
                echo '    both(dyn Counter(&cell), dyn Counter(&other))' ;;
            repeated)
                echo '    both(dyn Counter(&cell), dyn Counter(&cell))' ;;
            packed)
                echo '    counter = dyn Counter(&cell)'
                echo '    both(counter, counter)' ;;
            copied)
                echo '    counter = dyn Counter(&cell)'
                echo '    copy = counter'
                echo '    both(counter, copy)' ;;
        esac
    } > "$WORK/$form.elisa"
done
for compiler in "$STAGE0" "$STAGE1"; do
    "$compiler" -O0 -emit obj -o "$WORK/separate.o" "$WORK/separate.elisa"
    for form in repeated packed copied; do
        if "$compiler" -O0 -emit obj -o "$WORK/$form.o" "$WORK/$form.elisa" > "$WORK/$form.log" 2>&1; then
            echo "FAIL: $form exclusive receiver accepted" >&2
            exit 1
        fi
        grep -Eq 'mutable alias requires|refers to overlapping memory' "$WORK/$form.log"
    done
done
echo 'exclusive protocol arguments: PASS'

cat > "$WORK/reader.elisa" <<'ELISA'
protocol Reader:
    def read(self: Self&) -> i32
struct Cell:
    value: i32
impl Reader for Cell:
    def read(self: Self&) -> i32:
        self.value
def replace(cell: mutable Cell&) -> void:
    cell <- Cell{value: 0}
ELISA
cat > "$WORK/literal.elisa" <<'ELISA'
include "./reader.elisa"
def conflict() -> i32:
    cell: mutable Cell = Cell{value: 42}
    readers = [dyn Reader(&cell)]
    replace(&cell)
    readers[0].read()
ELISA
for target in cell other; do
    cat > "$WORK/push-$target.elisa" <<ELISA
include "./reader.elisa"
def check() -> i32 can[Memory.Allocate, Abort.Panic]:
    cell: mutable Cell = Cell{value: 42}
    other: mutable Cell = Cell{value: 1}
    readers: mutable darray[dyn Reader] = []
    next_cell = Cell{value: 2}
    readers.push(dyn Reader(&cell))
    readers.push(dyn Reader(&next_cell))
    replace(&$target)
    readers[0].read() + other.value
ELISA
done
cat > "$WORK/conditional.elisa" <<'ELISA'
include "./reader.elisa"
def conflict(enabled: bool) -> i32 can[Memory.Allocate, Abort.Panic]:
    cell: mutable Cell = Cell{value: 42}
    readers: mutable darray[dyn Reader] = []
    if enabled:
        if cell.value > 0:
            readers.push(dyn Reader(&cell))
    replace(&cell)
    readers[0].read() if enabled else 0
ELISA
for jump in break continue; do
    cat > "$WORK/$jump.elisa" <<ELISA
include "./reader.elisa"
def conflict(enabled: bool) -> i32 can[Memory.Allocate, Abort.Panic]:
    cell: mutable Cell = Cell{value: 42}
    readers: mutable darray[dyn Reader] = []
    for index in 0..<2:
        if enabled:
            readers.push(dyn Reader(&cell))
            $jump
        return 0
    replace(&cell)
    readers[0].read()
ELISA
done
cat > "$WORK/independent.elisa" <<'ELISA'
include "./reader.elisa"
def sibling(enabled: bool) -> i32 can[Memory.Allocate, Abort.Panic]:
    cell: mutable Cell = Cell{value: 42}
    readers: mutable darray[dyn Reader] = []
    if enabled:
        readers.push(dyn Reader(&cell))
    else:
        replace(&cell)
    readers[0].read() if enabled else cell.value
def scoped(enabled: bool) -> i32 can[Memory.Allocate, Abort.Panic]:
    cell: mutable Cell = Cell{value: 42}
    if enabled:
        readers: mutable darray[dyn Reader] = []
        readers.push(dyn Reader(&cell))
    replace(&cell)
    cell.value
def early(enabled: bool) -> i32 can[Memory.Allocate, Abort.Panic]:
    cell: mutable Cell = Cell{value: 42}
    readers: mutable darray[dyn Reader] = []
    if enabled:
        readers.push(dyn Reader(&cell))
        return readers[0].read()
    replace(&cell)
    cell.value
ELISA
for compiler in "$STAGE0" "$STAGE1"; do
    "$compiler" -emit obj -o "$WORK/live.o" "$WORK/push-other.elisa"
    "$compiler" -emit obj -o "$WORK/live.o" "$WORK/independent.elisa"
    for conflict in literal push-cell conditional break continue; do
        if "$compiler" -emit obj -o "$WORK/live.o" "$WORK/$conflict.elisa" > "$WORK/live.log" 2>&1; then
            echo "FAIL: $conflict live dynamic receiver conflict emitted an object" >&2
            exit 1
        fi
        grep -Fq 'mutable alias requires' "$WORK/live.log"
    done
done
echo 'dynamic receiver exclusivity: PASS'

cat > "$WORK/invalid.elisa" <<'ELISA'
protocol Painter:
    def paint(self: Self) -> i32
struct Missing:
    value: i32
def draw(painter: Painter) -> i32:
    return painter.paint()
def main() -> i32:
    return draw(painter: Missing{value: 1})
ELISA
cat > "$WORK/return.elisa" <<'ELISA'
protocol Painter:
    def paint(self: Self) -> i32
def valid(painter: Painter) -> i32:
    return painter.paint()
def invalid() -> Painter:
    return 0
ELISA
stage=0
for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -o "$WORK/invalid.o" "$WORK/invalid.elisa" > "$WORK/invalid.log" 2>&1; then
        echo 'FAIL: missing protocol implementation accepted' >&2; exit 1
    fi
    grep -q 'does not satisfy required interface fact' "$WORK/invalid.log"
    if "$compiler" -emit obj -o "$WORK/return.o" "$WORK/return.elisa" > "$WORK/return.log" 2>&1; then
        echo 'FAIL: protocol return value accepted' >&2; exit 1
    fi
    grep -q 'is a constraint, not a concrete value type' "$WORK/return.log"
    cp "$WORK/invalid.log" "$WORK/invalid.$stage.log"
    cp "$WORK/return.log" "$WORK/return.$stage.log"
    stage=$((stage + 1))
done
cmp "$WORK/invalid.0.log" "$WORK/invalid.1.log"
cmp "$WORK/return.0.log" "$WORK/return.1.log"
echo 'protocol parameter diagnostics: PASS'
