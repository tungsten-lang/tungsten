// Apple ARM64 shift window test. The Ruby driver assembles the actual
// runtime leaf and verifies that both binaries contain the tested bytes.
// Each of the four placements puts one boundary of each buffer against
// an inaccessible page. The other end of the output gets a canary.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#include <assert.h>

extern int64_t shift_words(uint64_t *, const uint64_t *, int64_t, int64_t);
static uint64_t *isolated(size_t size) {
  unsigned char *p = mmap(NULL, 3 * size, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
  assert(p != MAP_FAILED);
  assert(mprotect(p + size, size, PROT_READ | PROT_WRITE) == 0);
  return (uint64_t *)(p + size);
}

int main(void) {
  size_t bytes = (size_t)getpagesize();
  int64_t words = bytes / 8;
  uint64_t *src = isolated(bytes), *dst = isolated(bytes);
  for (int64_t j = 0; j < words; ++j)
    src[j] = UINT64_C(0x9e3779b97f4a7c15) * (j + 13) ^ (UINT64_C(1) << (j % 64));
  assert(mprotect(src, bytes, PROT_READ) == 0);
  int runs = 0;
  for (int n = 5; n <= 257; ++n) {
    for (int ends = 0; ends < 4; ++ends) {
      const uint64_t *in = (ends & 1) ? src + (words - n - 1) : src;
      uint64_t *out = (ends & 2) ? dst + (words - n) : dst;
      for (int shift = 1; shift < 64; ++shift) {
        if (ends & 2) out[-1] = 42;
        else out[n] = 42;
        assert(shift_words(out, in, n, shift) == 0);
        for (int i = 0; i < n; ++i) {
          uint64_t expected = (in[i] >> (64 - shift)) | (in[i+1] << shift);
          assert(out[i] == expected);
        }
        assert((ends & 2 ? out[-1] : out[n]) == 42);
        ++runs;
      }
    }
  }
  printf("%d ARM64 guarded window checks passed\n", runs);
}
