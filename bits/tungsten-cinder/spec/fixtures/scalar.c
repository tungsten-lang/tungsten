#include <assert.h>
#include <stdint.h>

typedef unsigned __int128 u128;

extern uint64_t branch_load(uint64_t *, uint64_t *, uint64_t);
extern uint64_t test_flags(uint64_t, uint64_t);
extern uint64_t slot_loop(uint64_t, uint64_t);
extern uint64_t four_bins(uint32_t *, uint64_t);
extern uint64_t repeat_mask(uint64_t, uint64_t);
extern uint64_t offset_flags(uint64_t, uint64_t);
extern uint32_t word_masks(uint32_t, uint32_t);
extern uint64_t mix_shifts(uint64_t, uint64_t);
extern uint32_t word_accumulate(uint32_t, uint32_t);
extern uint32_t signed_parts(uint32_t, uint32_t);
extern uint32_t funnel(uint32_t, uint32_t);
extern uint64_t rotate64(uint64_t, uint64_t);
extern void indexed_words(uint32_t *, uint64_t, uint32_t);
extern int32_t convert_word(int32_t, uint32_t);
extern void wide_shift(const u128 *, u128 *);

extern uint64_t signed_wide_parts(uint64_t, uint64_t);
extern void wide_arithmetic(const u128 *, const u128 *, u128 *);

extern uint64_t forward_args(uint64_t, uint64_t);
extern uint64_t large_frame(uint64_t, uint64_t, double, double);
extern uint64_t switch_join(uint64_t, uint64_t);

uint64_t combine_args(uint64_t x, uint64_t y, uint32_t shift) {
  return (x << shift) ^ (y + 11);
}

void touch_frame(uint8_t *buf) {
  buf[0] = 29;
  buf[1023] = 42;
}

static void check(uint64_t a, uint64_t b) {
  uint64_t p = a, q = 0;
  assert(branch_load(&p, &q, b) == 2 * a);
  assert(q == (b < a ? b : 0));
  assert(branch_load(&p, &p, b) == 2 * (b < a ? b : a));
  assert(test_flags(a, b) == (a < b ? ((a | 48) & 49) : a + 16));
  assert(forward_args(a, b) == combine_args(combine_args(a ^ b, a, 13), b, 27));
  assert(large_frame(a, b, 3.0, 5.0) == ((a * b) ^ (a + b)) + 23 + 29);
  assert(switch_join(a, b) == ((uint8_t)a == 255 ? (a ^ b) : (uint8_t)a == 7 ? a : b));
  uint32_t x = a, y = b;
  assert(repeat_mask(a, b) == ((a * UINT64_C(0x00ff00ff00ff00ff)) ^ (b * UINT64_C(0x5555555555555555))));
  assert(offset_flags(a, b) == (b < -UINT64_C(8192) ? a - 16773120 : b + 4096));
  int32_t mask = (x & 0xff00ffu) | (y ^ 0xaaaaaaaau);
  assert(word_masks(x, y) == (uint32_t)(mask >> 7));
  assert(mix_shifts(a, b) == b - ((a ^ (b >> 19)) << 17));
  assert(word_accumulate(x, y) == y - (x * y + x) * x);
  int32_t parts = (int32_t)x / 16 + (int32_t)y % 128;
  assert(signed_parts(x, y) == ((uint32_t)parts ^ (x % 512)));
  uint32_t pair = (x << 11) | (y >> 21);
  assert(funnel(x, y) == ((pair << (y & 31)) | (pair >> (-y & 31))));
  assert(rotate64(a, b) == ((a >> (b & 63)) | (a << (-b & 63))));
  uint32_t dst[4] = {0};
  indexed_words(dst, b & 3, x);
  for (int i = 0; i < 4; i++) assert(dst[i] == (i == (y & 3) ? x : 0));
  assert(convert_word(x, y) == (int32_t)(((double)(int32_t)x + y) * 0.25));
  u128 v = ((u128)a << 64) | b, out;
  wide_shift(&v, &out);
  assert(out == ((v << 13) ^ (u128)((__int128)v >> 77) ^ (v >> 49)));
  assert(signed_wide_parts(a, b) == (uint64_t)((int64_t)a / 256 - (int64_t)b % 1024));
  u128 other = ((u128)b << 64) | a;
  wide_arithmetic(&v, &other, &out);
  assert(out == v * other + (v >> 64) - other);
}

static void check_slots(uint64_t x) {
  uint64_t a = x, b = 5;
  for (uint64_t i = 0; i < 32; ++i) {
    assert(slot_loop(x, i) == (a ^ b) + 11);
    if (a & 1) {
      b = a;
      a += i;
    } else {
      a -= b;
    }
    a += 7;
  }
}

int main(void) {
  uint32_t bins[256] = {0};
  bins[255] = UINT32_MAX;
  assert(four_bins(bins, 0xff00ffff) == 4);
  assert(bins[255] == 2 && bins[0] == 1);
  assert(four_bins(bins, 0x04040404) == 4);
  assert(bins[4] == 4 && bins[0] == 1 && bins[255] == 2);

  uint64_t edges[] = {0, 1, 15, 16, 31, 32, 63, 64, 127, 128, 0x7fffffff, 0x80000000,
                      INT64_MAX, UINT64_C(1) << 63, -8193, -8192, -8191, -129, -16, -1};
  unsigned n = sizeof(edges) / sizeof(*edges);
  for (unsigned i = 0; i < n; ++i) check_slots(edges[i]);
  for (unsigned i = 0; i < n; i++)
    for (unsigned j = 0; j < n; j++) check(edges[i], edges[j]);
  uint64_t a = 17;
  for (int i = 0; i < 10000; i++) {
    uint64_t b = a * UINT64_C(6364136223846793005) + 1;
    check(a, b);
    a = b;
  }
}
