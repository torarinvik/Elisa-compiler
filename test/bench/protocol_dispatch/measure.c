// Each iteration depends on its predecessor. Compare a stable receiver and
// alternating receivers against corresponding manual method tables.
#define _POSIX_C_SOURCE 200809L
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

typedef uint64_t loop(uint64_t, size_t);
extern loop direct, known, erased, alternating;

typedef uint64_t method(const uint64_t *, uint64_t);
struct methods { method *mix; };

static uint64_t first(const uint64_t *salt, uint64_t value) {
    return ((value << 1) | (value >> 63)) ^ *salt;
}

static uint64_t second(const uint64_t *salt, uint64_t value) {
    return ((value << 3) | (value >> 61)) ^ *salt;
}

static uint64_t manual(uint64_t salt, size_t count) {
    static const struct methods a = {first}, b = {second};
    const struct methods *table = salt == 7 ? &a : &b;
    uint64_t value = 1;
    for (size_t i = 0; i < count; ++i)
        value = table->mix(&salt, value);
    return value;
}

static uint64_t manual_alternating(uint64_t salt, size_t count) {
    static const struct methods a = {first}, b = {second};
    const uint64_t other = salt;
    const struct { const uint64_t *data; const struct methods *table; }
        pairs[] = {{&salt, &a}, {&other, &b}};
    uint64_t value = 1;
    for (size_t i = 0; i < count; ++i) {
        size_t slot = i % 2;
        value = pairs[slot].table->mix(pairs[slot].data, value);
    }
    return value;
}

static uint64_t cpu_ns(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &now)) {
        perror("clock_gettime");
        exit(1);
    }
    return (uint64_t)now.tv_sec * 1000000000 + now.tv_nsec;
}

static int compare(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

int main(void) {
    enum { variants = 6, rounds = 12, count = 8000017 };
    loop *const functions[variants] = {
        direct, known, erased, manual, alternating, manual_alternating
    };
    const char *names[variants] = {
        "direct", "known", "selected", "manual", "alternating", "manual alternating"
    };
    uint64_t samples[variants][rounds];

    // Exercise both implementations, zero iterations and rotation boundaries.
    for (size_t n = 0; n <= 257; ++n) {
        uint64_t expected = manual(7, n);
        if (direct(7, n) != expected || known(7, n) != expected ||
            erased(7, n) != expected || erased(19, n) != manual(19, n) ||
            alternating(7, n) != manual_alternating(7, n)) {
            fprintf(stderr, "dispatch mismatch at count %zu\n", n);
            return 1;
        }
    }
    const uint64_t expected[] = {manual(7, count), manual_alternating(7, count)};
    for (int round = 0; round <= rounds; ++round) {
        for (int position = 0; position < variants; ++position) {
            int i = (position + round) % variants;
            uint64_t start = cpu_ns();
            uint64_t result = functions[i](7, count);
            uint64_t elapsed = cpu_ns() - start;
            uint64_t reference = expected[i >= 4];
            if (result != reference) {
                fprintf(stderr, "%s returned %" PRIu64 " instead of %" PRIu64 "\n",
                        names[i], result, reference);
                return 1;
            }
            if (round) samples[i][round - 1] = elapsed;
        }
    }
    for (int i = 0; i < variants; ++i) {
        qsort(samples[i], rounds, sizeof(uint64_t), compare);
        double median = (samples[i][rounds / 2 - 1] + samples[i][rounds / 2]) / 2.0;
        printf("%-19s %.3f ns/iteration (median of %d CPU samples)\n",
               names[i], median / count, rounds);
    }
}
