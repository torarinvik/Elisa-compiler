#include <stdio.h>
#include "abi_views.h"
int main(void){ int ok=1;
  float values[3] = {1.5f, 2.0f, 4.0f};
  ok &= sum_values(values, 3) == 7.5f;
  ok &= sum_values(values, 2) == 3.5f;
  ok &= sum_values(values, 0) == 0.0f;
  scale_values(values, 2, 2.0f);
  ok &= values[0] == 3.0f && values[1] == 4.0f && values[2] == 4.0f;
  uint8_t bytes[4] = {1, 2, 3, 4};
  ok &= count_bytes(bytes, 3) == 3;
  int32_t weights[3] = {5, 6, 7};
  ok &= weighted_sum(1, 2, 3, 4, 5, 6, 7, bytes, 4, weights, 2) == INT64_C(7654321) + INT64_C(10) * 10000000 + INT64_C(2) * 1000000000;
  ok &= weights[0] == 10 && weights[1] == 12 && weights[2] == 7;
  printf("%s\n", ok ? "ALL OK" : "FAILED"); return ok?0:1; }
