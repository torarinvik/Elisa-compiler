/* Runs one case of undefined_quotients.elisa: the number given as the only argument. */
#include <stdint.h>
#include <stdlib.h>

extern int64_t undefined_quotient(int64_t which, int64_t zero, int64_t minus_one);

int main(int count, char **arguments) {
    return count == 2 ? (int)undefined_quotient(atoll(arguments[1]), count - 2, 1 - count) : 92;
}
