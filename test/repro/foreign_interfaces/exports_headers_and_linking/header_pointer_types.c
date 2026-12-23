// Calls what header_pointer_types.elisa exports through its generated header, with variables of
// exactly the types that the header must name: a wrong one does not compile where the types of
// one width differ, as uint64_t and uintptr_t do on macOS.
#include "header_pointer_types.h"

#define IS(expression, type) _Static_assert(_Generic((expression), type: 1, default: 0), #expression " is not " #type)

extern struct Lent *any;

IS(any->words, uint64_t *);
IS(any->read_only, const uint64_t *);
IS(any->signed_only, int64_t *);
IS(any->sizes, uintptr_t *);
IS(any->sizes_only, const uintptr_t *);
IS(any->steps, intptr_t *);
IS(&any->count, uint64_t *);
IS(&any->size, uintptr_t *);
IS(&any->step, intptr_t *);
IS(&any->table, uint64_t (*)[3]);
IS(&any->aliased, uint64_t *);
IS(&any->aliases, uint64_t (*)[2]);
IS(&any->kind, uint64_t *);
IS(any->name, const char *);
IS(any->raw, void *);
IS(any->next, const struct Lent *);
IS(&last_seen, uint64_t *);
IS(&read_marks, int64_t (*)[2]);
IS(&header_lent_sum, uint64_t (*)(struct Lent *));
IS(&header_added, uint64_t *(*)(uint64_t *, const uint64_t *, const int64_t *, const uintptr_t *, const intptr_t *));
IS(&header_first_word, const uint64_t *(*)(const struct Lent *));
IS(&header_aliased, uint64_t (*)(uint64_t, uint64_t, uint64_t *));
IS(&header_visited, int64_t (*)(void (*)(void *, const uint64_t *, int64_t *), const uint64_t *, size_t));

static void count_large(void *first, const uint64_t *word, int64_t *counted) {
    (void)first;
    if (*word > 10) *counted += 1;
}

int main(void) {
    uint64_t words = 10, target = 0;
    const uint64_t read_only = 77;
    int64_t signed_only = 3;
    uintptr_t sizes = 1, sizes_only = 100;
    intptr_t steps = 2;
    struct Lent lent = {&words, &read_only, &signed_only, &sizes, &sizes_only, &steps, 1000, 1, 1, {0, 0, 10000},
                        100000, {0, 1000000}, 2, "lent", 0, 0};
    const uint64_t many[4] = {5, 11, 12, 10};
    if (header_lent_sum(&lent) != 1111115 || words != 13 || signed_only != -3) return 1;
    signed_only = 3;
    if (header_added(&target, &read_only, &signed_only, &sizes_only, &steps) != &target || target != 182) return 2;
    if (header_added(&target, &read_only, &signed_only, &sizes_only, 0) != &target || target != 180) return 3;
    if (header_first_word(&lent) != &read_only) return 4;
    if (header_aliased(40, 2, &target) != 40 || target != 42) return 5;
    if (header_visited(count_large, many, 4) != 2) return 6;
    if (last_seen != 5 || read_marks[1] != 8) return 7;
    return 0;
}
