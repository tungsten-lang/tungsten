// Fixed, read-only buffers. Validate each result against unsigned scalar
// arithmetic outside the timer. No dependency on a particular timer rate.
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>

typedef uint64_t kernel(const uint64_t *, size_t, size_t, uint64_t);
struct variant { const char *name; kernel *fn; unsigned width, mapped; };
#include "table.h"
enum { count = sizeof cases / sizeof cases[0] };
static _Alignas(128) uint64_t data[65536 + 1];
static uint64_t state = 7351381;

static uint64_t step(void) {
  state = state * UINT64_C(6364136223846793005) + 1;
  return state ^ (state >> 27);
}

static uint64_t now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

int main(void) {
  unsigned order[count];
  for (unsigned k = 0; k < count; ++k) order[k] = k;
  puts("name,words,offset,round,ns,checksum");
  for (unsigned scale = 0; scale < 2; ++scale) {
    size_t words = scale ? 65536 : 4096, passes = 4194304 / words;
    for (unsigned r = 0; r <= 12; ++r) {
      unsigned offset = r % 2;
      uint64_t mask = step(), sum[2] = {0, 0};
      for (size_t i = 0; i < words; ++i) {
        uint64_t x = step();
        data[offset + i] = x;
        sum[0] += x;
        sum[1] += x ^ mask;
      }
      for (unsigned k = count - 1; k; --k) {
        unsigned j = step() % (k + 1), tmp = order[k];
        order[k] = order[j];
        order[j] = tmp;
      }
      for (unsigned k = 0; k < count; ++k) {
        struct variant v = cases[order[k]];
        size_t blocks = words / (2 * v.width);
        uint64_t start = now();
        uint64_t total = v.fn(data + offset, blocks, passes, mask);
        uint64_t elapsed = now() - start;
        if (total != sum[v.mapped] * passes) {
          fprintf(stderr, "bad checksum in %s\n", v.name);
          return 1;
        }
        if (r) printf("%s,%zu,%u,%u,%" PRIu64 ",%" PRIu64 "\n",
                      v.name, words, offset, r, elapsed, total);
      }
    }
  }
}
