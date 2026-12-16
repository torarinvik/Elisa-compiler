# Sourced with the semantic reporter and fail function from call_arity_smoke.sh.
# Dynamic protocol type arguments and the single pack operand are independent.
reader_protocol='protocol Reader:
    type Item
    def read(self: Self&) -> Item'
out=$(printf '%s\ndef use(reader: dyn Reader[i32, bool]) -> i32:\n    0\n' "$reader_protocol" | "$RPT")
grep -Fq 'type "dyn Reader" expects 1 type arguments, got 2' <<< "$out" || fail "extra associated type accepted: $out"
out=$(printf '%s\ndef use(reader: dyn Reader) -> i32:\n    0\n' "$reader_protocol" | "$RPT")
grep -Fxq 'D 0' <<< "$out" || fail "hidden associated type rejected: $out"
out=$(printf '%s\ndef make() -> dyn Reader[i32]:\n    dyn Reader()\n' "$reader_protocol" | "$RPT")
grep -Fq 'function "dyn Reader" expects 1 arguments, got 0' <<< "$out" || fail "empty protocol pack accepted: $out"
out=$(printf 'def use(item: dyn Missing) -> i32:\n    0\n' | "$RPT")
grep -Fq 'unknown interface "Missing"' <<< "$out" || fail "undeclared dynamic protocol accepted: $out"

# A packed reader keeps its associated type even when the receiver was inferred.
reader_program="$reader_protocol
struct Count:
    value: i32
struct Distance:
    value: i32
struct Source:
    value: i32
impl Reader for Source:
    type Item = Count
    def read(self: Self&) -> Count:
        Count{value: self.value}
def consume(reader: dyn Reader[Count]) -> i32:
    reader.read().value
def main() -> i32:
    source = Source{value: 1}
    consume(dyn Reader(&source))"
out=$(printf '%s\n' "$reader_program" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "valid inferred receiver rejected: $out"
out=$(printf '%s\n' "$reader_program" | sed 's/Reader\[Count\]/Reader[Distance]/' | "$RPT")
grep -Fq 'argument 1 to "consume" expects Distance, got Count' <<< "$out" || fail "associated type mismatch accepted: $out"
out=$(printf '%s\n' "$reader_program" | sed 's/Reader(&source)/Reader(source)/' | "$RPT")
grep -Fq 'type "non-reference" does not satisfy' <<< "$out" || fail "unborrowed receiver accepted: $out"

# Passing the package by value carries the original borrow. Taking the
# address of the parameter instead refers to its own frame slot.
reader_helpers="${reader_program%def main*}
def borrow(source: Source&) -> dyn Reader[Count]:
    dyn Reader(source)
def identity(reader: dyn Reader[Count]) -> dyn Reader[Count]:
    reader
def forward(reader: dyn Reader[Count]) -> dyn Reader[Count]:
    identity(reader)"
out=$(printf '%s\n' "$reader_helpers" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "caller-owned reader rejected: $out"
for result in 'dyn Reader(&source)' 'borrow(&source)' 'forward(dyn Reader(&source))' 'held'; do
    out=$(printf '%s\ndef escape() -> dyn Reader[Count]:\n    source = Source{value: 1}\n    held = dyn Reader(&source)\n    %s\n' "$reader_helpers" "$result" | "$RPT")
    grep -Fq 'reference into function-local storage' <<< "$out" || fail "local reader escaped through $result: $out"
done
out=$(printf '%s\ndef slot(reader: dyn Reader[Count]) -> (dyn Reader[Count])&:\n    &reader\n' "$reader_helpers" | "$RPT")
grep -Fq 'returning a reference into function-local storage' <<< "$out" || fail "local reader slot escaped: $out"

# A method's error family governs catch coverage and the table slot ABI.
error_fixture="$REPO_ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_errors.elisa"
out=$("$RPT" < "$error_fixture")
[[ "$out" == $'P 0\nD 0' ]] || fail "complete dynamic catch rejected: $out"
out=$(sed '/Failure.Offline: -2/d' "$error_fixture" | "$RPT")
grep -Fq 'non-exhaustive catch over Failure; missing Failure.Offline' <<< "$out" || fail "incomplete dynamic catch accepted: $out"
out=$(sed -e '/^impl Provider/,$s/ -> Reply error\[Failure\]:/ -> Reply:/' -e '/^        raise Failure\./d' "$error_fixture" | "$RPT")
grep -Fq 'dyn Provider.query requires the exact protocol result type' <<< "$out" || fail "incompatible method ABI accepted: $out"

# The protocol controls authority even with an implementation that needs
# fewer permissions. Another protocol can declare a pure method of this name.
authority_source='protocol Reader:
    def read(self: Self&) -> i32 can[Unsafe.PointerCast]
protocol Plain:
    def read(self: Self&) -> i32
struct Cell:
    value: i32
impl Reader for Cell:
    def read(self: Self&) -> i32:
        self.value
def through(reader: dyn Reader) -> i32:
    reader.read()
def forward(reader: dyn Reader) -> i32:
    through(reader)
def unrelated(other: dyn Plain) -> i32:
    other.read()
def granted(reader: dyn Reader) -> i32:
    reader.read() can Unsafe.PointerCast
def inferred(flag: bool) -> i32:
    cell = Cell{value: 4}
    second = Cell{value: 5}
    access = dyn Reader(&cell) if flag else dyn Reader(&second)
    access.read()'
out=$(printf '%s\n' "$authority_source" | "$RPT")
[[ "$out" == $'P 0\nD 3\n'* && $(grep -c 'warning: call to' <<< "$out") == 3 ]] || fail "dynamic grant warnings: $out"
out=$(printf '# severity\n# unsafe\n%s\n' "$authority_source" | "$RPT")
[[ "$out" == $'P 0\nD 3\n'* && $(grep -c '^S 1$' <<< "$out") == 3 ]] || fail "strict dynamic grants: $out"
for site in 'L13 call to "read"' 'L15 call to "through"' 'L24 call to "read"'; do
    grep -Fq "$site requires can[Unsafe]" <<< "$out" || fail "missing unsafe grant at $site: $out"
done
out=$(printf '# severity\n%s\n' "$authority_source" | sed 's/Unsafe.PointerCast/Global.Read/g' | "$RPT")
[[ "$out" == $'P 0\nD 3\n'* && $(grep -c '^S 1$' <<< "$out") == 3 ]] || fail "global dynamic grants: $out"
for site in 'L12 call to "read"' 'L14 call to "through"' 'L23 call to "read"'; do
    grep -Fq "$site requires can[Global]" <<< "$out" || fail "missing global grant at $site: $out"
done

# An inferred result from a module keeps the module's protocol identity
# even when the caller declares a different protocol with the same name.
module_authority_source='protocol Reader:
    def read(self: Self&) -> i64

module Library:
    public:
        protocol Reader:
            def read(self: Self&) -> i64 can[Memory.Allocate]
        struct Fixed:
            value: i64
        impl Reader for Fixed:
            def read(self: Self&) -> i64:
                self.value
        def package(fixed: Fixed&) -> dyn Reader:
            dyn Reader(fixed)

def measure() -> i64:
    fixed = Library::Fixed{value: 42}
    reader = Library::package(&fixed)
    reader.read()'
out=$(printf '%s\n' "$module_authority_source" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'* ]] || fail "module protocol grant count: $out"
grep -Fq 'call to "read" requires can[Memory]' <<< "$out" || fail "lost module protocol grant: $out"

out=$(printf '%s\n' "$module_authority_source" |
    sed '/^protocol Reader:/{n;s/$/ can[Memory.Allocate]/;}; /^        protocol Reader:/{n;s/ can\[Memory.Allocate\]//;}' |
    "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "caller protocol shadowed the returned package: $out"

# Check both sides independently. A shared pack cannot grant exclusive access.
dispatch_fixture="$REPO_ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_dispatch.elisa"
out=$("$RPT" < "$dispatch_fixture")
[[ "$out" == $'P 0\nD 0' ]] || fail "shared receiver rejected: $out"
for section in '1,/^struct Offset:/' '/^impl Scorer for Offset:/,$'; do
    out=$(sed "${section}s/score(self: Self/score(self: mutable Self/" "$dispatch_fixture" | "$RPT")
    [[ $(grep -Fc 'dyn Scorer.score needs a matching borrowed Self& receiver' <<< "$out") == 4 ]] || fail "receiver mismatch accepted in $section: $out"
    if [[ "$section" == 1,* ]]; then
        [[ "$out" == $'P 0\nD 8\n'* && $(grep -Fc 'dyn Scorer requires a mutable receiver' <<< "$out") == 4 ]] || fail "read-only scorer accepted: $out"
    else
        [[ "$out" == $'P 0\nD 4\n'* ]] || fail "unexpected receiver diagnostic: $out"
    fi
done

# Dispatch passes the receiver separately from the protocol's explicit arguments.
out=$(sed 's/score(value: 10)/score()/' "$dispatch_fixture" | "$RPT")
grep -Fq 'function "score" expects 1 arguments, got 0' <<< "$out" || fail "missing dynamic argument accepted: $out"
out=$(sed 's/score(value: 10)/score(1, 2)/' "$dispatch_fixture" | "$RPT")
grep -Fq 'function "score" expects 1 arguments, got 2' <<< "$out" || fail "extra dynamic argument accepted: $out"
out=$(sed 's/score(value: 10)/score(true)/' "$dispatch_fixture" | "$RPT")
grep -Fq 'argument 1 to "score" expects i32, got bool' <<< "$out" || fail "dynamic literal mismatch accepted: $out"

# Resolve labels against the protocol even when no implementation is in scope.
dynamic_pick() {
    printf '%s\n' 'protocol Choice:' \
        '    def pick(self: Self&, value: i32, enabled: bool) -> i32' \
        'def apply(item: dyn Choice, flag: bool) -> i32:' \
        "    item.pick($1)" | "$RPT"
}
out=$(dynamic_pick 'enabled: flag, value: 2')
[[ "$out" == $'P 0\nD 0' ]] || fail "reordered dynamic arguments rejected: $out"
out=$(dynamic_pick 'enabled: flag, value: flag')
grep -Fq 'argument 1 to "pick" expects i32, got bool' <<< "$out" || fail "dynamic variable mismatch accepted: $out"
out=$(dynamic_pick '1, value: 2')
grep -Fq 'specifies parameter "value" more than once' <<< "$out" || fail "duplicate dynamic binding accepted: $out"
out=$(dynamic_pick 'wrong: 1, enabled: true')
grep -Fq 'has no parameter "wrong"' <<< "$out" || fail "unknown dynamic label accepted: $out"
out=$(dynamic_pick 'value: 1, true')
grep -Fq 'cannot use positional arguments after named arguments' <<< "$out" || fail "positional after named accepted: $out"

# Same representation, distinct associated state. Preserve the result identity
# through a nested call, a local binding and a second alias.
dynamic_state() {
    printf '%s\n' 'protocol Expert:
    type State
    def start(self: Self&) -> State
    def advance(self: Self&, previous: State) -> State
struct Count:
    value: i32
struct Distance:
    value: i32
def run(expert: dyn Expert[Count], other: dyn Expert[Distance]) -> Count:' "$1" | "$RPT"
}
out=$(dynamic_state '    state = expert.start()
    alias = state
    expert.advance(alias)')
[[ "$out" == $'P 0\nD 0' ]] || fail "valid associated alias rejected: $out"
for argument in 'other.start()' 'Distance{value: 1}'; do
    out=$(dynamic_state "    expert.advance($argument)")
    grep -Fq 'argument 1 to "advance" expects Count, got Distance' <<< "$out" || fail "crossed state accepted: $out"
    out=$(dynamic_state "    state = $argument
    alias = state
    expert.advance(alias)")
    grep -Fq 'argument 1 to "advance" expects Count, got Distance' <<< "$out" || fail "crossed alias accepted: $out"
done
out=$(dynamic_state '    state = false
    expert.advance(state)')
grep -Fq 'argument 1 to "advance" expects Count, got bool' <<< "$out" || fail "scalar state accepted: $out"
out=$(printf '%s\n' 'protocol Source:
    type Item
    def read(self: Self&) -> Item
    def accept(self: Self&, item: Item) -> Item
def run(target: dyn Source[i32], origin: dyn Source[bool]) -> i32:
    target.accept(origin.read())' | "$RPT")
grep -Fq 'argument 1 to "accept" expects i32, got bool' <<< "$out" || fail "nested primitive mismatch accepted: $out"

# Neither local inference nor forwarding through an alias erases the projection.
forward_reader() {
    printf '%s\n' "$reader_program" "def forward(left: dyn Reader[Count], right: dyn Reader[Distance], flag: bool) -> i32:
    source = Source{value: 1}
    selected = $1
    consume(selected)" | "$RPT"
}
out=$(forward_reader 'left if flag else dyn Reader(&source)')
[[ "$out" == $'P 0\nD 0' ]] || fail "compatible dynamic branches rejected: $out"
out=$(forward_reader 'right')
grep -Fq 'argument 1 to "consume" expects Count, got Distance' <<< "$out" || fail "forwarded state mismatch accepted: $out"
out=$(forward_reader 'left if flag else right')
grep -Fq 'ternary branches are incompatible: Count and Distance' <<< "$out" || fail "incompatible dynamic branches accepted: $out"
out=$(forward_reader 'dyn Reader(&source)')
[[ "$out" == $'P 0\nD 0' ]] || fail "inferred pack rejected: $out"
out=$(printf '%s\n' "$reader_program" 'def mismatched() -> i32:
    source = Source{value: 1}
    package_value = dyn Reader(&source)
    consume(package_value)' | sed 's/Reader\[Count\]/Reader[Distance]/;s/consume(dyn Reader(&source))/0/' | "$RPT")
grep -Fq 'argument 1 to "consume" expects Distance, got Count' <<< "$out" || fail "inferred dynamic pack lost its binding: $out"

# Getter synthesis must validate the receiver and return type even for unused methods.
field_reader='protocol Reading:
    def value(self: Self&) -> i64
struct Sample:
    value: i64
@derive(fields)
impl Reading for Sample:
    pass'
out=$(printf '%s\n' "$field_reader" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "fully derived implementation: $out"
for change in 's/value: i64/other: i64/' 's/value: i64/value: bool/' 's/self: Self&/self: Self/' 's/self: Self&/self: Self\&, extra: i32/'; do
    out=$(printf '%s\n' "$field_reader" | sed "$change" | "$RPT")
    grep -Fq '@derive(fields)' <<< "$out" || fail "invalid derived getter $change: $out"
done

out=$(printf '%s\n' "$field_reader" | sed 's/^    value: i64$/    private:\
        value: i64/' | "$RPT")
grep -Fq '@derive(fields)' <<< "$out" || fail "private field exposed through derivation: $out"

# The shared receiver remains borrowed after the packing call returns.
scorer_program='protocol Scorer:
    def score(self: Self&) -> i32
struct Offset:
    amount: i32
impl Scorer for Offset:
    def score(self: Self&) -> i32:
        self.amount
def relay(s: dyn Scorer) -> dyn Scorer:
    s
def pack_ref(x: Offset&) -> dyn Scorer:
    dyn Scorer(x)
def replace(x: mutable Offset&) -> void:
    x <- Offset{amount: 4}
def update(x: mutable Offset&, s: dyn Scorer) -> i32:
    replace(x)
    s.score()
def test(flag: bool) -> i32:
    left: mutable Offset = Offset{amount: 1}
    right: mutable Offset = Offset{amount: 2}'
for pack in 'pack_ref(&left)' 'dyn Scorer(&left)' 'relay(dyn Scorer(&left))' 'dyn Scorer(&right) if flag else dyn Scorer(&left)'; do
    out=$(printf '# severity\n%s\n    s = %s\n    copy = s\n    replace(&left)\n    copy.score()\n' "$scorer_program" "$pack" | "$RPT")
    [[ "$out" == *$'S 1\n'*'mutable alias requires'* ]] || fail "live receiver lost through $pack: $out"
    out=$(printf '%s\n    update(&left, %s)\n' "$scorer_program" "$pack" | "$RPT")
    grep -Fq 'overlapping memory' <<< "$out" || fail "overlapping receiver accepted through $pack: $out"
done
out=$(printf '%s\n    s = dyn Scorer(&right)\n    replace(&left)\n    update(&left, s)\n' "$scorer_program" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "disjoint receivers rejected: $out"

out=$(printf '# severity\n%s\n    items = [dyn Scorer(&right), dyn Scorer(&left)]\n    replace(&left)\n    items[1].score()\n' "$scorer_program" | "$RPT")
[[ "$out" == *$'S 1\n'*'mutable alias requires'* ]] || fail "collection lost receiver borrow: $out"
out=$(printf '%s\n    items = [dyn Scorer(&right), dyn Scorer(&left)]\n    items[1]\n' "$scorer_program" | sed 's/test(flag: bool) -> i32/test(flag: bool) -> dyn Scorer/' | "$RPT")
grep -Fq 'it dangles' <<< "$out" || fail "indexed local receiver escaped: $out"

# An exact projection can return the caller's receiver. An unknown slot
# must also account for the local receiver at index one.
for declaration in 'items' 'items: darray[dyn Scorer]'; do
    for slot in 0 1 index; do
        out=$(printf '%s\n' "${scorer_program%def test*}" "def pick(source: Offset&, index: usize) -> dyn Scorer:
    local = Offset{amount: 2}
    $declaration = [dyn Scorer(source), dyn Scorer(&local)]
    items[$slot]" | "$RPT")
        if [[ $slot == 0 ]]; then
            [[ "$out" == $'P 0\nD 0' ]] || fail "caller receiver rejected ($declaration): $out"
        else
            grep -Fq 'it dangles' <<< "$out" || fail "possible local receiver escaped at $slot ($declaration): $out"
        fi
    done
done

# A helper can return the first receiver through a literal array. Map that
# borrow back to the caller by formal name even when arguments are reversed.
indexed_lender="${scorer_program%def test*}
def pick(first: Offset&, second: Offset&) -> dyn Scorer:
    items = [dyn Scorer(first), dyn Scorer(second)]
    items[0]
def forward(external: Offset&) -> dyn Scorer:
    local = Offset{amount: 2}"
for arguments in '&local, external' 'second: external, first: &local'; do
    out=$(printf '%s\n    pick(%s)\n' "$indexed_lender" "$arguments" | "$RPT")
    grep -Fq 'it dangles' <<< "$out" || fail "indexed helper lost first receiver ($arguments): $out"
done
for arguments in 'external, &local' 'second: &local, first: external'; do
    out=$(printf '%s\n    pick(%s)\n' "$indexed_lender" "$arguments" | "$RPT")
    [[ "$out" == $'P 0\nD 0' ]] || fail "indexed helper retained second receiver ($arguments): $out"
done

# Same ABI, different method tables. Reject the write before dispatch.
registry_fixture="$REPO_ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_registry.elisa"
out=$("$RPT" < "$registry_fixture")
[[ "$out" == $'P 0\nD 0' ]] || fail "heterogeneous protocol registry rejected: $out"
registry_source=$(sed '/^def main/,$d' "$registry_fixture")
registry_source="$registry_source
protocol Other:
    def number(self: Self&) -> i32
impl Other for Offset:
    def number(self: Self&) -> i32:
        self.amount
def test() -> i32 can[Memory.Allocate, Abort.Panic]:
    offset = Offset{amount: 1}
    other = dyn Other(&offset)"
for operation in 'items: darray[dyn Scorer] = [other]' \
                 'items: darray[dyn Scorer] = [other for i in 0..<2]' \
                 'items = [dyn Scorer(&offset), other]' \
                 'items: mutable darray[dyn Scorer] = []\n    items.push(other)' \
                 'items: mutable darray[dyn Scorer] = [dyn Scorer(&offset)]\n    items[0] <- other' \
                 'items: darray[dyn Other] = [other]\n    _ = total(items)' \
                 'items: darray[dyn Other] = [other]\n    copy: darray[dyn Scorer] = items'; do
    out=$(printf '%s\n    %b\n    0\n' "$registry_source" "$operation" | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'* && "$out" == *'dyn Scorer'* && "$out" == *'dyn Other'* ]] || fail "incompatible registry operation $operation: $out"
done
for operation in 'items: darray[dyn Reader[Distance]] = [reader]' \
                 'items: mutable darray[dyn Reader[Distance]] = []\n    items.push(reader)'; do
    out=$(printf '%s\ndef test(reader: dyn Reader[Count]) -> i32 can[Memory.Allocate, Abort.Panic]:\n    %b\n    0\n' "${reader_program%def main*}" "$operation" | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'*'expects Distance, got Count'* ]] || fail "associated type lost on store: $out"
done
for result in 'dyn Other(offset)' 'return dyn Other(offset)'; do
    out=$(printf '%s\ndef wrong(offset: Offset&) -> dyn Scorer:\n    %s\n' "${registry_source%def test*}" "$result" | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'*'return type expects dyn Scorer, got dyn Other'* ]] || fail "incompatible return accepted: $out"
done

# Iteration preserves the method's required grant and propagates it to callers.
out=$({ printf '# severity\n# unsafe\n'; sed 's/value: i32) -> i32$/value: i32) -> i32 can[Unsafe.PointerCast]/' "$registry_fixture"; } | "$RPT")
[[ $(grep -c '^S 1' <<< "$out") == 2 && "$out" == *'call to "score" requires can[Unsafe]'* && "$out" == *'call to "total" requires can[Unsafe]'* ]] || fail "registry iteration lost permission: $out"

# An extern has no body to prompt a second check of its signature.
out=$(printf '%s\nextern read_item(reader: dyn Reader) -> i32\n' "$reader_protocol" | "$RPT")
grep -Fxq 'D 0' <<< "$out" || fail "hidden associated type rejected: $out"
out=$(printf '%s\nextern read_item(reader: dyn Reader[UnknownItem]) -> i32\n' "$reader_protocol" | "$RPT")
grep -Fq 'unknown type "UnknownItem"' <<< "$out" || fail "unknown extern binding accepted: $out"

# Associated types retain their order across a call, including an argument
# following the closing bracket of a multi-argument protocol application.
conversion='protocol Conversion:
    type Source
    type Target
    def convert(self: Self&, item: Source) -> Target
extern apply(conversion: dyn Conversion[i32, bool], value: i32) -> bool
def use(conversion: dyn Conversion[i32, bool]) -> bool can[Unsafe.RawExtern]:
    apply(conversion, 1)'
out=$(printf '%s\n' "$conversion" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "valid extern associated types rejected: $out"
out=$(printf '%s\n' "$conversion" | sed '/^extern /s/i32, bool/bool, i32/' | "$RPT")
grep -Fq 'argument 1 to "apply" expects bool, got i32' <<< "$out" || fail "swapped extern bindings accepted: $out"

hidden_program='protocol Expert:
    type State
    def start(self: Self&) -> State
    def advance(self: Self&, previous: State) -> State
def run(left: dyn Expert, right: dyn Expert) -> void:
    state = left.start()
    next_state = left.advance(state)'
out=$(printf '%s\n' "$hidden_program" | "$RPT")
grep -Fxq 'D 0' <<< "$out" || fail "same receiver state rejected: $out"
out=$(printf '%s\n' "$hidden_program" | sed 's/left.advance/right.advance/' | "$RPT")
grep -Fq 'incompatible hidden state' <<< "$out" || fail "crossed receiver state accepted: $out"

# A shadowed name denotes a different package only inside its block.
shadow_program="${hidden_program%    next_state*}    if true:
        left: dyn Expert = right
        inner_state = left.start()
        inner_next = left.advance(inner_state)
    outer_next = left.advance(state)"
out=$(printf '%s\n' "$shadow_program" | "$RPT")
grep -Fxq 'D 0' <<< "$out" || fail "receiver identity lost on block exit: $out"
out=$(printf '%s\n' "$shadow_program" | sed 's/advance(inner_state)/advance(state)/' | "$RPT")
grep -Fq 'incompatible hidden state' <<< "$out" || fail "shadowed receiver accepted outer state: $out"

# A hidden projection cannot be silently converted to a known representation.
for operand in state 'left.start()'; do
    out=$(printf '%s\n' "$hidden_program" | sed "s/right: dyn Expert/right: dyn Expert[i32]/;s/left.advance(state)/right.advance($operand)/" | "$RPT")
    grep -Fq 'incompatible hidden state' <<< "$out" || fail "hidden state used as i32: $out"
done
out=$(printf '%s\n' "$hidden_program" | sed 's/ -> void:/ -> i32:/;s/next_state = left.advance(state)/state/' | "$RPT")
grep -Fq 'return type expects i32, got incompatible hidden state' <<< "$out" || fail "hidden result escaped: $out"

# Conditional expressions preserve one projection only when both arms agree.
conditional_program=$(printf '%s\n' "$hidden_program" | sed 's/run(left:/run(flag: bool, left:/;s/advance(state)/advance(state if flag else left.start())/')
out=$(printf '%s\n' "$conditional_program" | "$RPT")
grep -Fxq 'D 0' <<< "$out" || fail "conditional lost hidden identity: $out"
out=$(printf '%s\n' "$conditional_program" | sed 's/else left.start()/else right.start()/' | "$RPT")
grep -Fq 'incompatible hidden state' <<< "$out" || fail "mixed conditional accepted: $out"
out=$(printf '%s\n' "$conditional_program" | sed 's/right: dyn Expert/right: dyn Expert[i32]/;s/left.advance/right.advance/' | "$RPT")
grep -Fq 'incompatible hidden state' <<< "$out" || fail "conditional revealed hidden state: $out"

exclusive_fixture="$REPO_ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_exclusive.elisa"
out=$("$RPT" < "$exclusive_fixture")
grep -Fxq 'D 0' <<< "$out" || fail "exclusive receiver rejected: $out"
out=$(sed 's/cell: mutable Cell/cell: Cell/' "$exclusive_fixture" | "$RPT")
grep -Fq 'dyn Counter requires a mutable receiver' <<< "$out" || fail "read-only receiver accepted: $out"
out=$(awk '/^    counter = dyn/ {print; print "    second = dyn Counter(&cell)"; next}
    {sub(/update\(counter\) == 42/, "update(counter) + update(second) == 88"); print}' "$exclusive_fixture" | "$RPT")
grep -Fq 'mutable alias requires' <<< "$out" || fail "overlapping exclusive borrows accepted: $out"
out=$(sed 's/cell: mutable Cell/cell: Cell/;s/def main() -> i32:/def main() -> i32 can[Unsafe.Alias]:/' "$exclusive_fixture" | "$RPT")
grep -Fq 'dyn Counter requires a mutable receiver' <<< "$out" || fail "alias grant changed receiver mutability: $out"

# The packing frame owns the storage. The last binding owns the drop.
owned_fixture="$REPO_ROOT/test/differential/cases/protocols_and_impls/dynamic_protocol_owned.elisa"
out=$("$RPT" < "$owned_fixture")
grep -Fxq 'D 0' <<< "$out" || fail "owned receiver rejected: $out"
out=$(sed 's/consume(move reader)/consume(reader)/' "$owned_fixture" | "$RPT")
grep -Fq 'must be moved explicitly' <<< "$out" || fail "owned package copied: $out"
for reuse in 'reader.read()' 'tracked.mark' 'consume(move reader)'; do
    out=$(sed "s/consume(move reader)/consume(move reader) + $reuse/" "$owned_fixture" | "$RPT")
    grep -Fq 'usage facts were consumed' <<< "$out" || fail "reuse after transfer accepted ($reuse): $out"
done
out=$(sed 's/reader = dyn Reader(move tracked)/reader = dyn Reader(\&tracked)/' "$owned_fixture" | "$RPT")
grep -Fq 'expects owned dyn Reader, got dyn Reader' <<< "$out" || fail "borrow became an owner: $out"
out=$({ sed '/^def transfer/,$d' "$owned_fixture"
    printf 'def escape(tracked: Tracked) -> owned dyn Reader:\n    dyn Reader(move tracked)\n'
} | "$RPT")
grep -Fq 'function-local storage' <<< "$out" || fail "owned receiver escaped the packing frame: $out"
