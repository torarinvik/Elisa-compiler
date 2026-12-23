/* Calls every function of exported_callback_parameters.elisa through its generated header.
 * Exits with the number of wrong answers. */
#include "callbacks.h"

static int32_t negated(int32_t value) { return -value; }
static int64_t tripled(int64_t value) { return value * 3; }
static int32_t is_large(uint64_t pass_number) { return pass_number == UINT64_C(1) << 40; }

static void add_weighted(void *context, int64_t index, const double *value) {
    *(double *)context += (double)index * *value;
}

static Reading clipped(Reading reading, int32_t scale, Limits limits) {
    double value = reading.value * scale > limits.high ? limits.high : reading.value * scale;
    return (Reading){reading.sensor + (int32_t)limits.count, value};
}

int main(void) {
    double total = 1.0;
    double weight = 2.5;
    Watcher watcher = {UINT64_C(1) << 40, is_large};
    int wrong = 0;
    wrong += apply_callback(negated, 7) != -7;
    wrong += visit_callback(add_weighted, &total, &weight) != 2 || total != 8.5;
    wrong += step_twice(tripled, INT64_C(1) << 40) != INT64_C(9) << 40;
    wrong += judge_reading(clipped, (Reading){5, 2.5}, (Limits){0.0, 7.25, 40}) != 52.25;
    wrong += watch_once(&watcher) != 1;
    return wrong;
}
