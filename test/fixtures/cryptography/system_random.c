/* Checks SystemRandom, first with the system's own call and then with a stand-in for it that is
   interrupted, gives a few bytes at a time or gives none. The object under test is linked with
   the call renamed to `stand_in`. */
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonRandom.h>
#else
#include <sys/random.h>
#endif

typedef bool drawing(unsigned char *bytes, size_t length);
drawing random_filled, random_fixed, random_grown, random_hidden;

enum { LENGTH = 40 };
static enum { SYSTEM, REFUSED, IN_PIECES, NOTHING, TOO_MANY } mode;
static unsigned calls;
static unsigned char next;

#ifdef __APPLE__
int stand_in(void *bytes, size_t length) {
    calls++;
    return mode == SYSTEM ? CCRandomGenerateBytes(bytes, length) : -1;
}
#else
ssize_t stand_in(void *bytes, size_t length, unsigned flags) {
    calls++;
    if (flags != 0)
        return -1;
    if (mode == SYSTEM)
        return getrandom(bytes, length, flags);
    if (mode == NOTHING)
        return 0;
    if (mode == TOO_MANY)
        return (ssize_t)length + 1;
    if (mode == REFUSED || calls % 2 == 1) {
        errno = mode == REFUSED ? ENOSYS : EINTR;
        return -1;
    }
    size_t given = length < 7 ? length : 7;
    for (size_t place = 0; place < given; place++)
        ((unsigned char *)bytes)[place] = ++next;
    return (ssize_t)given;
}
#endif

int main(void) {
    drawing *all[] = {random_filled, random_fixed, random_grown, random_hidden};
    bool right = true;
#define CHECK(condition) \
    do { if (!(condition)) { right = false; printf("drawing %zu does not hold: %s\n", index, #condition); } } while (0)
    for (size_t index = 0; index < sizeof all / sizeof *all; index++) {
        unsigned char first[LENGTH] = {0}, second[LENGTH] = {0}, zeroes[8] = {0};
        mode = SYSTEM;
        CHECK(all[index](first, LENGTH) && all[index](second, LENGTH));
        /* Wrong once in 2^64 runs for each group of eight. */
        for (size_t place = 0; place < LENGTH; place += 8) {
            CHECK(memcmp(first + place, zeroes, 8) != 0);
            CHECK(memcmp(first + place, second + place, 8) != 0);
        }
        mode = REFUSED;
        CHECK(!all[index](first, LENGTH));
#ifndef __APPLE__
        mode = NOTHING;
        CHECK(!all[index](first, LENGTH));
        mode = TOO_MANY;
        CHECK(!all[index](first, LENGTH));
        mode = IN_PIECES;
        calls = next = 0;
        CHECK(all[index](first, LENGTH));
        CHECK(calls == 12);
        for (size_t place = 0; place < LENGTH; place++)
            CHECK(first[place] == place + 1);
#endif
    }
    calls = 0;
    size_t index = 0;
    CHECK(random_filled(&next, 0) && calls == 0);
    return right ? 0 : 1;
}
