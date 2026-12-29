#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

typedef uint64_t kernel(uint64_t *, uint64_t, uint64_t, uint64_t);
struct variant { const char *name; kernel *fn; };
#include "table.h"
enum { count = sizeof cases / sizeof cases[0], n = 262144, words = 4096 };
static _Alignas(128) uint64_t input[words], work[words], sum[words];

static uint64_t now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

int main(void) {
  const uint64_t a = 1664525, b = 1013904223;
  puts("name,round,operations,ns,checksum");
  for (unsigned r = 0; r <= 24; ++r) {
    uint64_t seed = 131 + r, addr = 0, serial = 0, lanes[4] = {0, 1, 2, 3};
    for (int i = 0; i < words; ++i) {
      seed = seed * UINT64_C(6364136223846793005) + 1;
      input[i] = sum[i] = seed ^ (seed >> 31);
    }
    for (int i = 0; i < 8*n; ++i) {
      addr = input[addr] & (words - 1);
      lanes[i % 4] = lanes[i % 4] * a + b;
      serial = serial * a + b;
    }
    for (int i = 0; i < n; ++i) {
      uint64_t carry = 0;
      for (int j = 0; j < 8; ++j) {
        int k = j + (j >= 4 ? 4 : 0);
        unsigned __int128 z = (unsigned __int128)sum[k] + sum[k + 4] + carry;
        sum[k] = z;
        carry = z >> 64;
      }
    }
    uint64_t expected[] = {serial + 6, lanes[0] + lanes[1] + lanes[2] + lanes[3], addr + 6, 6};
    for (unsigned j = 0; j < count; ++j) {
      unsigned k = (j + r) % count;
      struct variant v = cases[k];
      memcpy(work, input, sizeof work);
      uint64_t start = now(), result = v.fn(work, n, a, b), elapsed = now() - start;
      if (result != expected[k / 2] || memcmp(work, k / 2 == 3 ? sum : input, sizeof work)) {
        fprintf(stderr, "incorrect %s\n", v.name);
        return 1;
      }
      if (r) printf("%s,%u,%u,%" PRIu64 ",%" PRIu64 "\n", v.name, r, 8*n, elapsed, result);
    }
  }
}
