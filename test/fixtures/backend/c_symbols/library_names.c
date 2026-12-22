#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

int64_t library_sum(int64_t value);

/* Each call goes through a volatile value, so the C compiler cannot answer it itself. */
int main(void) {
    volatile double base = 2.0;
    volatile int negative = -3;
    char text[] = "one two";
    int ends[2];
    char received[4] = {0};
    if (pow(base, 10.0) != 1024.0) return 1;
    if (abs(negative) != 3) return 2;
    if (index(text, 't') != text + 4) return 3;
    if (pipe(ends) != 0 || write(ends[1], "abc", 3) != 3) return 4;
    if (read(ends[0], received, 3) != 3 || strcmp(received, "abc") != 0) return 5;
    if (library_sum(4) != 0 - 1 - 2 - 7 + 4 + 6) return 6;
    /* The library exports a strlen of its own, which this program therefore calls. */
    size_t (*volatile length)(const char *) = strlen;
    if (length(text) != 99) return 7;
    return 0;
}
