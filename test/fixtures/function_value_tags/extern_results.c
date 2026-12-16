/* The C side of extern_results.elisa: functions that return a function pointer. */
#include <stdint.h>

struct pair { int64_t first; int64_t second; };

static int add_one(int value) { return value + 1; }
static int add_many(int value) { return value + 100000; }
static double scale(double value, int factor) { return value * factor; }
static int read_number(int *number) { return *number; }
static struct pair twins(int64_t value) { struct pair result = {value, value + 1}; return result; }

int (*c_choose(int which))(int) { return which == 0 ? add_one : add_many; }
double (*c_scaler(void))(double, int) { return scale; }
int (*c_reader(void))(int *) { return read_number; }
struct pair (*c_twins(void))(int64_t) { return twins; }
int (*c_same(int (*action)(int)))(int) { return action; }
