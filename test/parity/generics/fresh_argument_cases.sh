# Sourced by the call checker with REPO_ROOT, RPT and fail.
owner_fixture="$REPO_ROOT/test/differential/cases/type_name_resolution/fresh_owner.elisa"
out=$("$RPT" < "$owner_fixture")
[[ "$out" == $'P 0\nD 0' ]] || fail "matching owner rejected: $out"

for call in 'right.read(token)' 'right.read(handle: token)' 'right.read(left.issue())' \
            'read(right, token)' 'read(right, issue(left))' \
            'read(create[fresh](20), issue(create[fresh](20)))' \
            'read(handle: token, pool: right)' 'read(right, relay(token))'; do
    out=$({ printf 'def relay[T](item: T) -> T:\n    item\n'; sed "s/read(left, token)/$call/" "$owner_fixture"; } | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'* && "$out" == *'to "read" expects $fresh@'*', got $fresh@'* ]] || fail "owner mismatch for $call: $out"
done

# Both arms must produce the same nominal owner, even through UFCS.
out=$(sed 's/else issue(left)/else issue(right)/' "$owner_fixture" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'* && "$out" == *'ternary branches are incompatible: $fresh@'* ]] || fail "conditional mixed resource owners: $out"

out=$({ sed '/^    token =/,$d' "$owner_fixture"; cat <<'ELISA'
    token =
        if left.value > 1:
            left.issue()
        else:
            right.issue()
    0
ELISA
} | "$RPT")
[[ "$out" == $'P 0\nD 1\n'* && "$out" == *'ternary branches are incompatible: $fresh@'* ]] || fail "multiline conditional mixed resource owners: $out"

# A user-declared type named fresh remains an ordinary shared argument.
out=$({ printf 'struct fresh:\n    tag: i32\n'; sed 's/read(left, token)/read(right, token)/' "$owner_fixture"; } | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "declared fresh type lost its identity: $out"

# A stored specialization delays identity creation until each invocation.
factory_fixture="$REPO_ROOT/test/differential/cases/type_name_resolution/fresh_factory.elisa"
out=$("$RPT" < "$factory_fixture")
[[ "$out" == $'P 0\nD 0' ]] || fail "factory alias rejected: $out"
for factory in factory alias; do
    out=$(sed "s/right = alias/right = $factory/;s/read(left, token)/read(right, token)/" "$factory_fixture" | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'* && "$out" == *'to "read" expects $fresh@'*', got $fresh@'* ]] || fail "owner reused by $factory: $out"
done

# A collection cannot give independent owners the same element type.
for body in '(factory(1), i)' '[factory(1)]' '(outer, i)' 'create[fresh](1)' 'factory(1)' 'issue(factory(1))' 'outer' 'issue(outer)' 'factory(1).value'; do
    out=$({ sed '/^def main/,$d' "$owner_fixture"; cat <<ELISA
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    factory = create[fresh]
    outer = factory(1)
    values = [$body for i in 0..<2]
    0
ELISA
    } | "$RPT")
    case "$body" in
        outer|'(outer, i)'|'issue(outer)'|'factory(1).value')
            [[ "$out" == $'P 0\nD 0' ]] || fail "shared owner or scalar rejected for $body: $out" ;;
        *)
            [[ "$out" == $'P 0\nD 1\n'*"iteration-local fresh identity"* ]] || fail "collected owner for $body: $out" ;;
    esac
done

# Preserve owner arguments when constructing and reading a collection.
for owner in left right; do
    for operation in 'read(OWNER, tokens[0])' 'read(OWNER, [issue(left)][0])' \
                     'for token in tokens:\n        _ = read(OWNER, token)\n    0' \
                     'copies = [token for token in tokens]\n    read(OWNER, copies[0])'; do
        out=$({ sed '/^def main/,$d' "$owner_fixture"
            printf 'def main() -> i32 can[Memory.Allocate, Abort.Panic]:\n'
            printf '    left = create[fresh](1)\n    right = create[fresh](2)\n'
            printf '    tokens = [issue(left) for i in 0..<2]\n    %b\n' "${operation/OWNER/$owner}"
        } | "$RPT")
        if [[ "$owner" == left ]]; then
            [[ "$out" == $'P 0\nD 0' ]] || fail "matching collected owner rejected for $operation: $out"
        else
            [[ "$out" == $'P 0\nD 1\n'*'to "read" expects $fresh@'* ]] || fail "owner lost in $operation: $out"
        fi
    done
done
out=$(sed 's/token = .*/token = [issue(left), issue(right)]/; s/    0 if read.*/    0/' "$owner_fixture" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'*'array literal element expects $fresh@'* ]] || fail "mixed owners in array literal: $out"

collection_fixture="$REPO_ROOT/test/differential/cases/type_name_resolution/fresh_collection.elisa"
out=$("$RPT" < "$collection_fixture")
[[ "$out" == $'P 0\nD 0' ]] || fail "collection round trip rejected: $out"
out=$(sed 's/left.read(token)/right.read(token)/' "$collection_fixture" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'*'to "read" expects $fresh@'* ]] || fail "owner lost through loop expression: $out"

# The two components have identical layouts. Only their owners distinguish them.
for projection in 'box.item.item' 'pair[0]' 'first' '(issue(left), issue(right))[0]'; do
    out=$(sed "s/read(left, first)/read(right, $projection)/" "$collection_fixture" | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'*'to "read" expects $fresh@'* ]] || fail "owner lost through $projection: $out"
done
out=$(sed 's/first, second = pair/first, second = (box.item.item, issue(right))/;s/read(right, second)/read(left, second)/' "$collection_fixture" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'*'to "read" expects $fresh@'* ]] || fail "owner lost in destructuring: $out"

# Qualified declarations must agree on the owner even when the enclosing
# types differ and one parameter is borrowed. Layout equality is insufficient.
branch_fixture=$(cat <<'ELISA'
struct First:
    id: u64
struct Second:
    id: u64
struct Tree[Owner]:
    id: u64
struct Tip[Owner]:
    id: u64

module Branch:
    public:
        def read[Owner](tree: Tree[Owner]&, tip: Tip[Owner]) -> u64:
            return tree.id + tip.id
        def relay[T](tip: Tip[T]) -> Tip[T]:
            return tip

def check(tree: Tree[First], tip: Tip[Second]) -> u64:
    return Branch::read(&tree, tip)
ELISA
)
for call in 'read(&tree, tip)' 'read(tip: tip, tree: &tree)' 'read(&tree, Branch::relay(tip))'; do
    source_text="${branch_fixture%Branch::read*}Branch::$call"
    out=$(printf '%s\n' "$source_text" | "$RPT")
    [[ "$out" == $'P 0\nD 1\n'*'argument 2 to "Branch.read" expects First, got Second' ]] || fail "crossed owner in $call: $out"
    out=$(printf '%s\n' "${source_text/Tip[[]Second]/Tip[First]}" | "$RPT")
    [[ "$out" == $'P 0\nD 0' ]] || fail "matching owner in $call: $out"
done
out=$(printf '%s\n' "$branch_fixture" | sed 's/read\[Owner\]/read[Owner, Other]/;s/tree: Tree\[Owner\]\&, tip: Tip\[Owner\]/tree: Tree[Owner]\&, tip: Tip[Other]/' | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "independent owners rejected: $out"

# Projecting through a borrowed generic field must substitute the owner.
projected=$(cat <<ELISA
${branch_fixture%def check*}
struct Retained[Owner]:
    tree: Tree[Owner]
struct Bundle[Owner]:
    retained: Retained[Owner]
def check(bundle: Bundle[First], tip: Tip[Second]) -> u64:
    return Branch::read(&bundle.retained.tree, tip)
ELISA
)
out=$(printf '%s\n' "$projected" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'*'argument 2 to "Branch.read" expects First, got Second' ]] || fail "crossed projected owner: $out"
out=$(printf '%s\n' "${projected/Tip[[]Second]/Tip[First]}" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "matching projected owner: $out"

# Each qualified factory application introduces a distinct identity, even
# when the factory is fallible and both calls receive the same value.
qualified_factory=$(cat "$REPO_ROOT/test/differential/cases/type_name_resolution/fresh_qualified.elisa")
out=$(printf '%s\n' "$qualified_factory" | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "qualified factory rejected: $out"
out=$(printf '%s\n' "${qualified_factory/left, token/right, token}" | "$RPT")
[[ "$out" == $'P 0\nD 1\n'*'argument 2 to "Store.read" expects $fresh@'*', got $fresh@'* ]] || fail "qualified factory mixed owners: $out"
