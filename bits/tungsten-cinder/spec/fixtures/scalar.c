#include <assert.h>
#include <stdint.h>

typedef unsigned __int128 u128;

extern uint64_t sparse_args(u128, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t,
                            double, double, double, double, double, double, double, double,
                            uint64_t, u128, double, double, uint64_t);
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
extern uint64_t signed_reciprocals(uint64_t, uint64_t);
extern void wide_arithmetic(const u128 *, const u128 *, u128 *);

extern uint64_t forward_args(uint64_t, uint64_t);
extern uint64_t large_frame(uint64_t, uint64_t, double, double);
extern uint64_t switch_join(uint64_t, uint64_t);

uint64_t combine_args(uint64_t x, uint64_t y, uint32_t shift) {
  return (x << shift) ^ (y + 11);
}

extern uint64_t call_loop(int64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t,
                          uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);

extern uint64_t nested_calls(int64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t,
                             uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);

static void check_nested(void) {
  const uint64_t p[] = {3, 5, 7, 11, 13, 17, 19, 23, 29, 31};
  unsigned exits = 0;
  for (int64_t n = -2; n <= 128; ++n) {
    uint64_t x = UINT64_MAX - n;
    for (int64_t i = n; i > 0; --i) {
      for (unsigned m = 3; m; --m) {
        x = combine_args(x, i, 3);
        if ((x & 63) == 17) {
          exits++;
          goto post;
        }
      }
      x ^= i;
    }
  post:
    for (int64_t i = n; i > 0; --i) {
      x = (i & 1) ? combine_args(x, i, 1) : x ^ i;
      if (i == 17) break;
    }
    for (unsigned j = 0; j < 26; ++j)
      for (unsigned k = 0; k < 10; ++k) x = ((x * p[k] ^ p[k]) + p[k]) * p[k];
    assert(nested_calls(n, UINT64_MAX - n, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31) == x);
  }
  assert(exits && exits < 128);
}

extern int64_t sparse_join(int64_t);
extern uint64_t feedback_loop(int64_t, uint64_t, uint64_t);
extern uint64_t conditional_feedback(int64_t, uint64_t);
extern uint64_t signed_extract(int64_t);
extern uint64_t signed_extension(int64_t);

uint64_t feedback_step(uint64_t x) { return x * 137 + 1103; }

static void check_call_loop(void) {
  const uint64_t p[] = {3, 5, 7, 11, 13, 17, 19, 23, 29, 31};
  for (int64_t n = -2; n < 80; ++n) {
    uint64_t x = UINT64_MAX - n;
    uint64_t state = x;
    for (int64_t i = 0; i < n; ++i) state = feedback_step(state);
    assert(feedback_loop(n, x, 221) == (state ^ 221));
    uint64_t conditional = x;
    for (int64_t i = 0; i < n; ++i)
      conditional = feedback_step(conditional) ^ ((i & 3) ? 91 : 0);
    assert(conditional_feedback(n, x) == conditional);
    int64_t v = (int64_t)state;
    assert(signed_extract(v) == ((v >> 59) & 31));
    assert(signed_extension(v) == ((v >> 60) & 31));
    for (int64_t i = n; i > 0; --i) x = combine_args(x, i, 3);
    for (unsigned i = 2; i < 7; ++i) {
      for (unsigned j = 0; j < 10; ++j) x = ((x * p[j] ^ p[j]) + p[j]) * p[j];
      x += i;
    }
    assert(call_loop(n, UINT64_MAX - n, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 2) == x);
  }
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
  assert(signed_reciprocals(a, b) ==
         (uint64_t)((int64_t)a / 3 ^ (int64_t)b % 1000000007 ^ (int64_t)a / INT64_MAX ^ (int64_t)b % 10));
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

struct descriptor { uint64_t *data; int32_t start; };
extern uint64_t indexed_alias(uint64_t *, uint64_t, uint64_t, uint64_t *);
extern uint64_t indexed_acc(struct descriptor *, uint64_t, int64_t);
extern int64_t tree_result(int64_t);

static int64_t fold_reference(int64_t n) {
  return n < 3 ? n : fold_reference(n - 2) ^ fold_reference(n - 3);
}

static void check_indexed(void) {
  uint64_t slots[16] = {0}, expected[16] = {0};
  struct descriptor header = {slots + 1, -1};
  assert(indexed_alias(slots, 2, 3, slots + 5) == 291 + 13 + 13);
  assert(indexed_alias(slots, 2, 3, slots + 6) == 291 + 291 + 35);
  expected[5] = 291;
  expected[6] = 13;
  for (int64_t n = -1; n < 128; ++n) {
    uint64_t seed = UINT64_MAX - n, state = seed;
    int64_t i = (seed & 1) ? 1 : 2;
    uint64_t t = i == 1 ? 7 : 11;
    uint64_t actual = indexed_acc(i < n ? &header : 0, seed, n);
    for (; i < n; ++i) {
      state = (state * 69069 + 237) & 65535;
      t ^= (expected[state >> 12] += i);
    }
    assert(actual == state + i + t);
    for (int j = 0; j < 16; ++j) assert(slots[j] == expected[j]);
  }
}

extern uint64_t guarded_update(uint64_t *, int64_t);
extern uint64_t guarded_read(uint64_t *, int64_t);
extern uint64_t fits_payload(uint64_t, _Bool);

static void check_guarded(void) {
  // A skipped store must not write back even an unchanged word.
  static const uint64_t readonly[] = {UINT64_MAX};
  assert(guarded_update((uint64_t *)readonly, 1) == ((2 ^ 4) + ((11 + 4) ^ 2)));
  uint64_t xs[67], ys[67];
  for (int64_t n = -2; n <= 67; ++n) {
    for (int j = 0; j < n; ++j)
      xs[j] = ys[j] = (j % 3 == 0) ? UINT64_MAX - j : (uint64_t)(j * 13);
    uint64_t a = 3, b = 7, c = 11;
    for (int64_t i = n; i > 0; --i) {
      uint64_t v = ys[i - 1], aa = a + v;
      if (v < b) ys[i - 1] = aa;
      c = (c + (a > v ? a + b : b - a)) ^ aa;
      b ^= a;
      a = aa;
    }
    assert(guarded_update(n > 0 ? xs : 0, n) == (a ^ b) + c);
    for (int j = 0; j < n; ++j) assert(xs[j] == ys[j]);
    assert(guarded_read(xs, n) == (uint64_t)(n > 0 ? n : 0));
  }
  assert(fits_payload(8191, 0) && fits_payload(127, 1));
  assert(!fits_payload(128, 1) && !fits_payload(8191, 1));
}

int main(void) {
  assert(sparse_args(1, 37, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14,
                     15, 16, 17, 29.75, 41) == 107);
  check_indexed();
  check_guarded();
  for (int64_t k = -128; k <= 192; ++k) {
    int64_t expected = k == 0 ? 21 : k == 17 ? 32 : k == 41 ? 43 : k == 63 ? 54 : k + 91;
    assert(sparse_join(k) == expected);
  }
  check_call_loop();
  check_nested();
  for (int n = -4; n <= 25; ++n) assert(tree_result(n) == fold_reference(n));
  uint32_t bins[256] = {0};
  bins[255] = UINT32_MAX;
  assert(four_bins(bins, 0xff00ffff) == 4);
  assert(bins[255] == 2 && bins[0] == 1);
  assert(four_bins(bins, 0x04040404) == 4);
  assert(bins[4] == 4 && bins[0] == 1 && bins[255] == 2);

  uint64_t edges[] = {0, 1, 15, 16, 31, 32, 63, 64, 127, 128, 0x7fffffff, 0x80000000,
                      INT64_MAX, UINT64_C(1) << 63, -INT64_MAX, -1000000007, -1000000008, -30,
                      -8193, -8192, -8191, -129, -16, -1};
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
