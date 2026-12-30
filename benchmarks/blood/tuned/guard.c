// Benchmark the exact IR fixture. Time only the loop and inspect the whole
// array afterwards so a compiler cannot discard its conditional writes.
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

extern uint64_t guarded_update(uint64_t *, int64_t);

static uint64_t now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

int main(int argc, char **argv) {
  if (argc != 3) return 1;
  size_t n = strtoul(argv[1], NULL, 10);
  uint64_t state = strtoull(argv[2], NULL, 10);
  uint64_t *data = calloc(n, sizeof *data);
  if (!data) return 2;
  for (size_t i = 0; i < n; ++i) {
    state = state * UINT64_C(6364136223846793005) + 1;
    data[i] = state ^ (state >> 27);
  }
  uint64_t start = now();
  uint64_t result = guarded_update(data, n);
  uint64_t elapsed = now() - start;
  for (size_t i = 0; i < n; ++i) result += data[i];
  printf("%" PRIu64 " %" PRIu64 "\n", elapsed, result);
  free(data);
}
