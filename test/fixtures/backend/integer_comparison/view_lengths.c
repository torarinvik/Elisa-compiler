/* Asks view_lengths.elisa about a view with 2 elements, or with SIZE_MAX of them for the argument "long". */
#include <stddef.h>
#include <stdint.h>

extern int32_t is_before_the_end(const uint8_t *numbers, size_t length, int64_t place);

int main(int count, char **arguments) {
    static const uint8_t numbers[2] = {1, 2};
    (void)arguments;
    if (count > 1) return is_before_the_end(numbers, SIZE_MAX, 0);
    return is_before_the_end(numbers, 2, 1) == 1 && is_before_the_end(numbers, 2, 2) == 0 && is_before_the_end(numbers, 2, -1) == 1 ? 0 : 1;
}
