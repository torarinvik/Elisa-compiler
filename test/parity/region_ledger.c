/*
 * Counts how often every region block of a program is given back. The program calls
 * `counted_arena_free` in place of the runtime's `arena_free`: the block is overwritten and kept,
 * so its address stays unique, a second release of it is seen, and a use after the release reads
 * values that no program of the test makes. `counted_arena_reset` in place of `arena_reset`
 * overwrites what the region held before the region starts anew.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { ABI_VERSION = 1, LARGEST_COUNT = 65536 };

struct region {
    struct region *next;
    size_t used_words;
};

struct arena {
    struct region *begin;
    struct region *end;
    size_t end_index;
};

struct block {
    uintptr_t header;
    unsigned char *data;
    unsigned releases;
};

static struct block blocks[LARGEST_COUNT];
static size_t block_count;

uint32_t elisa_profile_allocation_negotiate(uint32_t version) {
    (void)version;
    return 0;
}

void elisa_profile_allocation_event_v1(uint32_t kind, uintptr_t address, size_t size, uintptr_t old_address,
                                       size_t old_size, uintptr_t arena, size_t region) {
    (void)kind; (void)address; (void)size; (void)old_address; (void)old_size; (void)arena; (void)region;
}

static struct block *block_of(uintptr_t header) {
    for (size_t index = 0; index < block_count; index++)
        if (blocks[index].header == header) return &blocks[index];
    return NULL;
}

static void report(void) {
    size_t kept = 0, repeated = 0;
    for (size_t index = 0; index < block_count; index++) {
        kept += blocks[index].releases == 0;
        repeated += blocks[index].releases > 1;
    }
    fprintf(stderr, "regions: %zu made, %zu kept, %zu given back more than once\n", block_count, kept, repeated);
}

uint32_t elisa_profile_region_layout_negotiate(uint32_t version) {
    atexit(report);
    return version == ABI_VERSION ? ABI_VERSION : 0;
}

void elisa_profile_region_layout_v1(uintptr_t arena, size_t region, uintptr_t header, uintptr_t data, size_t capacity) {
    (void)arena; (void)region; (void)capacity;
    struct block *known = block_of(header);
    if (known != NULL && known->releases == 0) return;
    /* What was given back is kept, so only a block in a frame that has ended has its address again. */
    if (known != NULL) known->header = 0;
    if (block_count == LARGEST_COUNT) abort();
    blocks[block_count++] = (struct block){header, (unsigned char *)data, 0};
}

static void overwrite(struct arena *arena, unsigned releases) {
    for (struct region *region = arena->begin; region != NULL; region = region->next) {
        struct block *block = block_of((uintptr_t)region);
        if (block == NULL) continue;
        block->releases += releases;
        memset(block->data, 0xA5, region->used_words * sizeof(uintptr_t));
    }
}

void counted_arena_free(struct arena *arena) {
    overwrite(arena, 1);
    memset(arena, 0, sizeof *arena);
}

extern void arena_reset(struct arena *arena);

void counted_arena_reset(struct arena *arena) {
    overwrite(arena, 0);
    arena_reset(arena);
}
