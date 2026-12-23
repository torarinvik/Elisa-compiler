/* Runs the functions of equal_time.elisa under valgrind with their secret marked as undefined.
   Valgrind then reports every branch and every memory address that depends on the secret. The
   last two functions do so on purpose: a check that does not report them proves nothing.
   Exits with 0 when all is as it should be, 1 when it is not, and 77 outside valgrind. */
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <valgrind/memcheck.h>

typedef void operation(const unsigned char *secret, size_t secret_length, unsigned char *result, size_t result_length);

operation equal_time_words_chosen, equal_time_entry_read, equal_time_kept_and_wiped, equal_time_codes_made, equal_time_keys_derived, equal_time_message_signed, equal_time_secret_agreed;
operation equal_time_message_sealed, equal_time_message_opened;
operation equal_time_branch_on_secret, equal_time_place_from_secret;
typedef bool comparison(const unsigned char *secret, size_t secret_length);
comparison equal_time_rows_compared, equal_time_codes_checked;

static void rows_compared(const unsigned char *secret, size_t secret_length, unsigned char *result, size_t result_length) {
    bool same = equal_time_rows_compared(secret, secret_length);
    memcpy(result, &same, result_length);
}

static void codes_checked(const unsigned char *secret, size_t secret_length, unsigned char *result, size_t result_length) {
    bool same = equal_time_codes_checked(secret, secret_length);
    memcpy(result, &same, result_length);
}

static const struct {
    const char *name;
    operation *run;
    size_t secret_length, result_length;
    /* How many uses have to show: none, the one that says something no secret, or some. */
    enum { NONE, ONE, SOME } shown;
} cases[] = {
    {"words chosen", equal_time_words_chosen, 24, 8, NONE},
    {"entry read", equal_time_entry_read, 8, 8, NONE},
    {"rows compared", rows_compared, 64, 1, NONE},
    {"kept and wiped", equal_time_kept_and_wiped, 48, 48, NONE},
    {"HMAC made", equal_time_codes_made, 200, 96, NONE},
    {"HMAC checked", codes_checked, 64, 1, NONE},
    {"HKDF", equal_time_keys_derived, 64, 200, NONE},
    {"key made, message signed", equal_time_message_signed, 200, 96, NONE},
    /* Whether the other key was a weak one is what the caller gets to know. */
    {"X25519", equal_time_secret_agreed, 64, 32, ONE},
    {"ChaCha20-Poly1305 sealed", equal_time_message_sealed, 332, 432, NONE},
    /* Whether a message was genuine is what its caller gets to know. */
    {"ChaCha20-Poly1305 opened", equal_time_message_opened, 332, 300, ONE},
    {"control: branch on a secret", equal_time_branch_on_secret, 2, 1, SOME},
    {"control: place from a secret", equal_time_place_from_secret, 1, 8, SOME},
};

int main(void) {
    if (!RUNNING_ON_VALGRIND) {
        puts("not run under valgrind: nothing was checked");
        return 77;
    }
    bool as_expected = true;
    for (size_t index = 0; index < sizeof cases / sizeof *cases; index++) {
        unsigned char secret[512], result[512] = {0};
        for (size_t place = 0; place < sizeof secret; place++)
            secret[place] = (unsigned char)(place * 37 + index);
        VALGRIND_MAKE_MEM_UNDEFINED(secret, cases[index].secret_length);
        unsigned before = VALGRIND_COUNT_ERRORS;
        cases[index].run(secret, cases[index].secret_length, result, cases[index].result_length);
        unsigned uses = VALGRIND_COUNT_ERRORS - before;
        VALGRIND_MAKE_MEM_DEFINED(result, sizeof result);
        bool right = cases[index].shown == SOME ? uses > 0 : uses == cases[index].shown;
        printf("%s: %u uses of the secret that show%s\n", cases[index].name, uses, right ? "" : ", WRONG");
        as_expected = as_expected && right;
    }
    return as_expected ? 0 : 1;
}
