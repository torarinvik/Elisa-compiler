/* The other side of narrow_values.elisa. Optimised C widens a narrow argument or result by the
 * rules of the platform, so it shows where the bits above the number are not its extension. */
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

int64_t unknown(int64_t value) { return value; }

int64_t widen_i8(int8_t value) { return value; }
int64_t widen_u8(uint8_t value) { return value; }
int64_t widen_i16(int16_t value) { return value; }
int64_t widen_u16(uint16_t value) { return value; }
int64_t widen_bool(bool value) { return value; }
int64_t widen_step(int8_t value) { return value; }
int64_t widen_port(uint16_t value) { return value; }
void *address_of_widen_i8(void) { return (void *)widen_i8; }

int64_t sum_of_twelve(int8_t a, uint8_t b, int16_t c, uint16_t d, int8_t e, uint8_t f, int16_t g, uint16_t h, int8_t i, uint8_t j, int16_t k, bool l) {
    return (int64_t)a + b + c + d + e + f + g + h + i + j + k + l;
}

int64_t sum_of_views(const int32_t *items, size_t length, int8_t step, const int32_t *more, size_t more_length, uint16_t port) {
    return items[length - 1] + step + more[more_length - 1] + port + (int64_t)length * 5;
}

int64_t sum_of_variadic(int32_t count, ...) {
    va_list arguments;
    int64_t sum = 0;
    va_start(arguments, count);
    for (int32_t index = 0; index < count; index++) sum += va_arg(arguments, int);
    va_end(arguments);
    return sum;
}

int64_t call_back(int8_t (*narrow)(int64_t), uint16_t (*port)(int64_t), bool (*is_odd)(int64_t), int64_t value) {
    return (int64_t)narrow(value) + port(value) + is_odd(value);
}

int8_t exported_i8(int64_t value);
uint8_t exported_u8(int64_t value);
int16_t exported_i16(int64_t value);
uint16_t exported_u16(int64_t value);
bool exported_bool(int64_t value);

int64_t call_exports(void) {
    int64_t wrong = 0;
    wrong += (int64_t)exported_i8(255) != -1;
    wrong += (int64_t)exported_u8(300) != 44;
    wrong += (int64_t)exported_i16(65535) != -1;
    wrong += (int64_t)exported_u16(65536 + 7) != 7;
    wrong += (int64_t)exported_bool(513) != 1;
    return wrong;
}
