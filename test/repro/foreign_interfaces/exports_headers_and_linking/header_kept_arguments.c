#include "header_kept_arguments.h"

int main(void) {
    float first = 3.0f, second = 5.0f;
    Bound bound = bound_bind(&first, 2.0f);
    if (bound_product(&bound) != 6.0f) return 1;
    first = 4.0f;
    if (bound_product(&bound) != 8.0f) return 2;
    bound_rebind(&bound, &second);
    if (bound_product(&bound) != 10.0f) return 3;
    return weight_doubled(&second) == 10.0f ? 0 : 4;
}
