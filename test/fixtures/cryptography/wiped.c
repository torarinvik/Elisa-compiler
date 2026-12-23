/* Shows that a secret is gone when its owner has ended. The objects under test are linked with
   `free` renamed to `inspected_free`, which looks at the memory before giving it back, and every
   function runs on a stack of its own, which is searched afterwards for pieces of the secret. */
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <malloc/malloc.h>
#define allocated malloc_size
#else
#include <malloc.h>
#define allocated malloc_usable_size
#endif

typedef void operation(const unsigned char *secret, size_t secret_length, unsigned char *result, size_t result_length);

operation wiped_after_use, wiped_from_stack, left_on_stack;
operation wiped_codes_whole, wiped_codes_in_parts, traces_of_codes;
operation wiped_signing, traces_of_signing, wiped_deriving, traces_of_deriving;
operation wiped_agreeing, traces_of_agreeing, wiped_sealing, traces_of_sealing;

enum { SECRET = 64, STACK = 1 << 20, PIECE = 8, CODES = 320, SIGNING = 400, DERIVING = 96, AGREEING = 32, SEALING = 288 };
enum { TRACES = CODES + SIGNING + DERIVING + AGREEING + SEALING };

static size_t released, released_unwiped;
static unsigned char secret[SECRET];
/* What an operation makes of the secret and must not leave behind either. */
static unsigned char traces[TRACES];

/* Whether `bytes` hold a piece of the secret or, starting at a whole word of 32 bits, of a trace. */
static bool holds_piece(const unsigned char *bytes, size_t length) {
    for (size_t place = 0; place + PIECE <= length; place++) {
        for (size_t first = 0; first + PIECE <= SECRET; first++)
            if (memcmp(bytes + place, secret + first, PIECE) == 0)
                return true;
        for (size_t first = 0; first + PIECE <= TRACES; first += 4)
            if (memcmp(bytes + place, traces + first, PIECE) == 0)
                return true;
    }
    return false;
}

void inspected_free(void *place) {
    released++;
    released_unwiped += holds_piece(place, allocated(place));
    free(place);
}

void seen_by_c(unsigned char *bytes) { (void)bytes; }

struct run {
    operation *work;
    const unsigned char *secret;
};

static void *started(void *argument) {
    struct run *run = argument;
    unsigned char result[SECRET];
    /* The end of a thread works on its stack too. Room above the work keeps it from writing
       over what the work left, and its address in a volatile pointer keeps it from being
       optimised away. */
    unsigned char room[STACK / 4];
    unsigned char *volatile kept = room;
    kept[0] = 0;
    run->work(run->secret, SECRET, result, sizeof result);
    return NULL;
}

/* Whether the stack that `work` ran on holds a piece of the secret afterwards. */
static bool leaves_on_stack(operation *work) {
    unsigned char *stack;
    if (posix_memalign((void **)&stack, 1 << 14, STACK) != 0)
        exit(2);
    memset(stack, 0, STACK);
    pthread_attr_t attributes;
    pthread_t thread;
    struct run run = {work, secret};
    if (pthread_attr_init(&attributes) != 0 || pthread_attr_setstack(&attributes, stack, STACK) != 0 ||
        pthread_create(&thread, &attributes, started, &run) != 0 || pthread_join(thread, NULL) != 0)
        exit(2);
    bool found = holds_piece(stack, STACK);
    free(stack);
    return found;
}

int main(void) {
    for (size_t place = 0; place < SECRET; place++)
        secret[place] = (unsigned char)(place * 151 + 43);
    bool right = true;
#define CHECK(condition) \
    do { if (!(condition)) { right = false; printf("does not hold: %s\n", #condition); } } while (0)
    traces_of_codes(secret, SECRET, traces, CODES);
    traces_of_signing(secret, SECRET, traces + CODES, SIGNING);
    traces_of_deriving(secret, SECRET, traces + CODES + SIGNING, DERIVING);
    traces_of_agreeing(secret, SECRET, traces + CODES + SIGNING + DERIVING, AGREEING);
    traces_of_sealing(secret, SECRET, traces + TRACES - SEALING, SEALING);
    released = released_unwiped = 0;
    leaves_on_stack(wiped_after_use);
    CHECK(released == 1);
    CHECK(released_unwiped == 0);
    CHECK(!leaves_on_stack(wiped_from_stack));
    CHECK(!leaves_on_stack(wiped_codes_whole));
    CHECK(!leaves_on_stack(wiped_deriving));
    CHECK(!leaves_on_stack(wiped_sealing));
    released = 0;
    CHECK(!leaves_on_stack(wiped_codes_in_parts));
    CHECK(released == 2);
    CHECK(released_unwiped == 0);
    released = 0;
    CHECK(!leaves_on_stack(wiped_signing));
    CHECK(released == 1);
    CHECK(released_unwiped == 0);
    released = 0;
    CHECK(!leaves_on_stack(wiped_agreeing));
    CHECK(released == 2);
    CHECK(released_unwiped == 0);
    /* Were this not found, the search above would prove nothing. */
    CHECK(leaves_on_stack(left_on_stack));
    return right ? 0 : 1;
}
