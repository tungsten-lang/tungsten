/* Run Cinder-generated functions from independent threads and check the ABI. */
#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

extern uint64_t repeat_fill(uint64_t *, uint64_t *, int64_t, int64_t);
extern uint64_t find_byte(const uint8_t *, uint64_t, uint8_t);
extern uint64_t fetch_inc(uint64_t *);
extern int try_replace(uint32_t *, uint32_t, uint32_t, uint32_t *);
extern uint64_t replace64(uint64_t *, uint64_t, uint64_t);
extern uint16_t exchange16(uint16_t *, uint16_t);
extern uint8_t subtract8(uint8_t *, uint8_t);
extern uint64_t toggle(uint64_t *, uint64_t);
extern uint32_t set_bits(uint32_t *, uint32_t);
extern uint32_t keep_bits(uint32_t *, uint32_t);
extern void publish(uint32_t *, uint32_t);
extern uint32_t receive(uint32_t *);
extern uint32_t ready(uint32_t *);
extern void put_float(float *, double);
extern double get_float(float *);
extern float compute(float, float);
extern int32_t convert(int32_t);
extern int32_t select_slots(int32_t);
extern int32_t narrow_quotient(int8_t, int8_t);
extern int32_t narrow_remainder(int16_t, int16_t);
extern void choose_wide(uint64_t *, int8_t, int32_t);
extern int64_t switch_join(int64_t);
extern int64_t sum_before(int64_t);
extern uint64_t replace_neighbor(uint64_t *, uint64_t, uint64_t);
extern double replace_previous(double *, double);
extern double copy_bits(uint64_t *, const uint64_t *, int64_t, int64_t);
extern uint64_t multiply_both(uint64_t, uint64_t, uint64_t);
extern int64_t stop_at(int64_t, int64_t);
extern double scaled_square(double);
extern void rotate_slots(uint64_t *, uint64_t);
extern void widen_element(uint64_t *, const uint16_t *, uint64_t);
extern uint64_t signed_test(const uint16_t *, uint64_t);
extern double rotate_sum(double, double, uint64_t);
extern uint64_t magnitude1(uint64_t);
extern uint64_t magnitude8(uint64_t);
extern uint64_t magnitude16(uint64_t);
extern uint64_t magnitude32(uint64_t);
extern uint64_t magnitude64(uint64_t);
extern uint64_t exact_step(int64_t);
extern uint64_t recompute(uint64_t);
extern uint64_t sum_countdowns(uint64_t);
extern uint64_t repeat_xor(const uint64_t *, int64_t, uint64_t, int64_t);
extern uint64_t repeat_header(const uint64_t **, int64_t, uint64_t, const int32_t *);
extern uint64_t repeat_sum(const uint64_t *, int64_t, uint64_t, int64_t);
extern uint64_t series(uint32_t *, uint64_t, int64_t);
extern uint64_t sum_steps(uint64_t, uint64_t, uint64_t);
extern uint64_t pair_check(int64_t, int64_t, uint64_t);
extern uint64_t bounded_product(uint64_t);
extern uint64_t advance(int64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t search_count(double, double, uint64_t);
extern uint64_t weighted_distance(uint64_t, uint64_t);
extern uint64_t load_or_zero(uint64_t *);
extern uint64_t shared_arm(uint64_t);
extern uint64_t fill_range(uint64_t *, uint64_t, int64_t, uint64_t);
extern uint64_t fold_range(const uint64_t *, int64_t, uint64_t, uint64_t);

enum { THREADS = 4, ITERATIONS = 10000 };
static uint64_t count, parity;
static uint32_t replaced, message[2];

static void *increment(void *arg) {
    uint64_t sum = 0;
    uint32_t expected = 0, seen;
    for (int i = 0; i < ITERATIONS; i++) {
        sum += fetch_inc(&count);
        toggle(&parity, 1);
        while (!try_replace(&replaced, expected, expected + 1, &seen)) {
            assert(seen != expected);
            expected = seen;
        }
        assert(seen == expected);
        expected++;
    }
    *(uint64_t *)arg = sum;
    return NULL;
}

static void *send_messages(void *unused) {
    (void)unused;
    for (uint32_t i = 1; i <= ITERATIONS; i++) {
        while (ready(message)) {}
        publish(message, i);
    }
    return NULL;
}

extern int64_t affine(void *, void *, int64_t, double, double);
struct view { int32_t start; int32_t pad; double *slots; };
extern int64_t axpy_view(struct view *, struct view *, int64_t, double);
extern int64_t combine(void *, void *, void *, int64_t, double);
extern int64_t displaced(void *, void *, int64_t, double, double);
extern int64_t shift_four(float *, int64_t, float);
extern int64_t shift_fma(double *, int64_t, double, double);
extern int64_t inplace(float *, float *, int64_t, float, float);
extern void pair(double *, double, double, double);

extern int64_t cast_loop(double *, int64_t *, uint64_t, int64_t, _Bool);

double convert_step(int64_t *count) {
    return (double)++*count;
}

static void check_maps(void) {
    const int shifts[] = {-64, -8, -1, 0, 1, 7, 8, 15, 16, 56, 63, 64, 80};
    unsigned char src[512], ref[512], original[512];
    for (unsigned i = 0; i < sizeof original; ++i)
        original[i] = (unsigned char)(i * 37 + 9);
    for (int n = -1; n <= 35; ++n) {
        for (unsigned j = 0; j < sizeof shifts / sizeof shifts[0]; ++j) {
            int delta = shifts[j];
            memcpy(ref, original, sizeof ref);
            for (int i = 0; i < n; ++i) {
                double x;
                memcpy(&x, ref + 80 + i * 8, 8);
                volatile double product = x * 1.125;
                x = product - 0.75;
                memcpy(ref + 80 + i * 8 + delta, &x, 8);
            }
            memcpy(src, original, sizeof src);
            assert(affine(src + 80, src + 80 + delta, n, 1.125, -0.75) == (n > 0 ? n : 0));
            assert(memcmp(src, ref, sizeof src) == 0);
            memcpy(src, original, sizeof src);
            assert(displaced(src + 93, src + 69 + delta, n, 1.125, -0.75) == (n > 0 ? n : 0));
            assert(memcmp(src, ref, sizeof src) == 0);
        }
        // Either source can depend on a previous store. Exercise both
        // distances together, including partial and exact overlaps.
        for (unsigned j = 0; j < sizeof shifts / sizeof shifts[0]; ++j) {
            for (unsigned k = 0; k < sizeof shifts / sizeof shifts[0]; ++k) {
                int a = 96 - shifts[j], b = 96 - shifts[k];
                memcpy(ref, original, sizeof ref);
                for (int i = 0; i < n; ++i) {
                    double x, y;
                    memcpy(&x, ref + a + i * 8, 8);
                    memcpy(&y, ref + b + i * 8, 8);
                    volatile double product = x * 1.125;
                    y -= product;
                    memcpy(ref + 96 + i * 8, &y, 8);
                }
                memcpy(src, original, sizeof src);
                assert(combine(src + a, src + b + 13, src + 96, n, 1.125) == (n > 0 ? n : 0));
                assert(memcmp(src, ref, sizeof src) == 0);
            }
        }
        // Header accesses must stay behind the zero-trip test. Signed
        // starts give exact aliasing and forward and backward overlaps.
        if (n <= 0) assert(axpy_view(NULL, NULL, n, 0.75) == 0);
        for (int gap = -10; gap <= 10; ++gap) {
            double values[56], want[56];
            for (int i = 0; i < 56; ++i) values[i] = want[i] = i + 1.0 + 0x1p-27;
            struct view x = { -3, 0, values + 13 }, y = { gap, 0, values + 10 };
            for (int i = 0; i < n; ++i)
                want[10 + gap + i] = fma(want[10 + i], -1.0 + 0x1p-27, want[10 + gap + i]);
            assert(axpy_view(&x, &y, n, -1.0 + 0x1p-27) == (n > 0 ? n : 0));
            assert(memcmp(values, want, sizeof values) == 0);
        }
        // The setup adds seven once. Only the fallback increments the
        // counter in the loop, returning a different factor each time.
        for (int start = 0; start < 2; ++start) {
            for (int fast = 0; fast < 2; ++fast) {
                double dst[36];
                for (int i = 0; i < 36; ++i) dst[i] = i + 0.25;
                int64_t count = 0;
                uint64_t tag = fast ? UINT64_C(0x4000000000000001) : 1;
                int bound = n - !start;
                int trips = bound > 0 ? bound : 0;
                assert(cast_loop(dst, &count, tag, n, start) == trips);
                assert(count == 7 + (fast ? 0 : trips));
                for (int i = 0; i < 36; ++i) {
                    double k = i >= trips ? 1.0 : (fast ? 2.0 : 8.0 + i);
                    assert(dst[i] == (i + 0.25) * k);
                }
            }
        }
        float items[36];
        for (int i = 0; i < 36; ++i) items[i] = i - 0.25f;
        assert(inplace(items, NULL, n, 0, 2.0f) == (n > 0 ? n : 0));
        for (int i = 0; i < 36; ++i)
            assert(items[i] == (i < n ? 2.25f - i : i - 0.25f));
        float shifted[40], expected[40];
        for (int i = 0; i < 40; ++i) shifted[i] = expected[i] = i + 0.5f;
        for (int i = 0; i < n; ++i) expected[i + 4] = 2.0f - expected[i];
        assert(shift_four(shifted, n, 2.0f) == (n > 0 ? n : 0));
        assert(memcmp(shifted, expected, sizeof shifted) == 0);
        double fused[40], reference[40];
        for (int i = 0; i < 40; ++i) fused[i] = reference[i] = i + (1.0 + 0x1p-27);
        for (int i = 0; i < n; ++i) reference[i + 4] = fma(reference[i], 1.0 - 0x1p-27, -1.0);
        assert(shift_fma(fused + 1, n, 1.0 - 0x1p-27, -1.0) == (n > 0 ? n : 0));
        assert(memcmp(fused, reference, sizeof fused) == 0);
    }
    double two[] = {1.25, -0.5};
    pair(two, 0.75, 0.5, -2.0);
    assert(two[0] == -3.25 && two[1] == 0.5);
}

extern uint64_t guarded_sum(const uint64_t *, int64_t, int64_t);
extern void adjacent(double *);
extern int64_t signed_at(const int32_t *, int64_t);
extern int64_t case_series(int64_t);
extern int64_t case_irregular(int64_t);
extern uint64_t funnel_mix(uint64_t, uint64_t);

static void check_series(void) {
    for (int64_t i = -64; i <= 64; ++i) {
        int64_t expected = 42;
        for (int k = 0; k < 4; ++k)
            if (i == -9 + 8 * k) expected = 17 - 3 * k;
        assert(case_series(i) == expected);
        assert(case_irregular(i) == (i == 12 ? 17 : i == 5 ? -42 : i == -7 ? 11 : 99));
        uint64_t x = (uint64_t)i * UINT64_C(6364136223846793005);
        uint64_t y = x + 91;
        assert(funnel_mix(x, y) == (((x << 11) | (y >> 53)) ^ ((x << 59) | (y >> 5))));
    }
    assert(case_series(INT64_MIN) == 42 && case_series(INT64_MAX) == 42);
    assert(case_irregular(INT64_MIN) == 3 && case_irregular(INT64_MAX) == 8);
}

extern uint64_t leaf_mix(uint64_t, double, uint64_t, double, uint64_t,
                         uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, double, double, double);

extern double leaf_constant(double, double);
extern uint64_t step_xor(uint64_t, uint64_t);

static void check_leaf(void) {
    for (uint64_t i = 1; i <= 256; ++i) {
        assert(leaf_constant(i, 0.25) == 2.75 * i);
        assert(step_xor(i, 47) == (i ^ 47) * 13 + 117);
        uint64_t sum = ((i + 9) ^ (i ^ 29)) - ((i - 3) + 13 * i);
        double value = ((double)i * 0.5 + 3.25) * -1.5 - 0.75;
        uint64_t bits;
        memcpy(&bits, &value, sizeof(bits));
        assert(leaf_mix(i, i, 9, 0.5, i, 29, i, 3, 13, i, 3.25, -1.5, 0.75) == (sum ^ bits));
    }
}

extern double fp_chain(uint64_t, double);
double step_fp(double x) { return x + 1.25; }

extern uint64_t call_chain(uint64_t, double);

uint64_t step_word(uint64_t x) { return x * 13 + 117; }

uint64_t combine_args(uint64_t n, double first, double b, double c, double d, double e,
                      double f, double g, double h, double last) {
    return n + (uint64_t)(first + b + c + d + e + f + g + h + last);
}

extern uint64_t publish_bits(int64_t, double, double);
extern uint64_t publish_mix(int64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t published;

static void check_motion(void) {
    uint64_t word = 17;
    const int trips[] = {-1, 0, 1, 2, 63, 0, -10, 127};
    for (unsigned i = 0; i < sizeof trips / sizeof trips[0]; ++i) {
        double x = 0.375;
        for (int j = 0; j < trips[i]; ++j) x = (x * 3.75) * (1.0 - x);
        if (trips[i] > 0) {
            memcpy(&word, &x, sizeof word);
            word += UINT64_C(1) << 48;
        }
        assert(publish_bits(trips[i], 0.375, 3.75) == word);
        assert(published == word);
        const uint64_t m = UINT64_C(6364136223846793005);
        uint64_t state = i + 42;
        for (int j = 0; j < trips[i]; ++j) state = state * m + 7;
        if (trips[i] > 0) word = state;
        assert(publish_mix(trips[i], i + 42, m, 7) == state);
        assert(published == word);
    }
    const int32_t words[] = {INT32_MIN, -1, 0, INT32_MAX};
    for (int i = 0; i < 4; ++i) assert(signed_at(words + 1, i - 1) == words[i]);
    double data[] = {3.25, 0.5, 1.0, 5.0, -2.75};
    adjacent(data);
    assert(data[0] == -1.75 && data[1] == 3.25 && data[2] == 1.0);
    assert(data[3] == 5.0 && data[4] == -2.75);
    uint64_t src[65], left = 17, right = 17;
    assert(guarded_sum(NULL, -1, -1) == 17 && guarded_sum(NULL, 0, 1) == 17);
    for (int64_t n = 1; n <= 65; ++n) {
        uint64_t v = n * 31;
        src[n - 1] = v;
        left = (left + v) ^ 123;
        right = (right - v) * 3;
        assert(guarded_sum(src, n, -1) == left);
        assert(guarded_sum(src, n, 1) == right);
    }
}

extern int64_t triangle(double *, double *, _Bool);

static void check_triangle(void) {
    assert(triangle(NULL, NULL, 1) == -1);
    for (int offset = -5; offset <= 5; ++offset) {
        double a[15], expected[15];
        for (int k = 0; k < 15; ++k) a[k] = expected[k] = k + 0.25;
        for (int i = 0; i < 5; ++i) {
            for (int j = i + 1; j < 5; ++j) {
                double y = expected[5 + offset + j];
                expected[5 + i] -= y;
                expected[5 + offset + j] = expected[5 + i] + y;
            }
        }
        assert(triangle(a + 5, a + 5 + offset, 0) == 5);
        assert(memcmp(expected, a, sizeof a) == 0);
    }
}

extern double paired_norm(const double *, const double *, double *);

static void check_paired_norm(void) {
    double a[] = {3.0, -4.0, 8.0}, b[] = {6.0, -8.0};
    assert(paired_norm(a, b, a + 1) == 25.0);
    assert(a[1] == -3.0 && a[2] == 4.0);
    const double x[] = {-0.0, INFINITY}, y[] = {0.0, INFINITY};
    assert(isnan(paired_norm(x, y, a)));
    assert(signbit(a[0]) && a[0] == 0.0 && isnan(a[1]));
}

extern double fma_f64(double, double, double);
extern float fma_f32(float, float, float);

extern uint16_t pack_double(double);
extern uint16_t pack_float(float);
extern double unpack_double(uint16_t);
extern float unpack_float(uint16_t);
extern double half_memory(uint16_t *, double);

static void check_half(void) {
    uint16_t slots[] = {17, 0, 23};
    /* A round via binary32 would give the even neighbor instead. */
    assert(pack_double(1.0 + 0x1p-11 + 0x1p-40) == 0x3c01);
    assert(pack_double(1.0 + 0x1p-11) == 0x3c00);
    assert(pack_float(1.0f + 3 * 0x1p-11f) == 0x3c02);
    assert(pack_double(-0x1p-25) == 0x8000);
    assert(pack_double(65520.0) == 0x7c00);
    assert(half_memory(slots + 1, -0x1p-24) == -0x1p-24);
    assert(slots[0] == 17 && slots[1] == 0x8001 && slots[2] == 23);
    for (unsigned i = 0; i <= UINT16_MAX; ++i) {
        float f = unpack_float(i);
        double d = unpack_double(i);
        if ((i & 0x7fff) > 0x7c00) {
            assert(isnan(f) && isnan(d));
        } else {
            assert((double)f == d);
            assert(pack_double(d) == i && pack_float(f) == i);
        }
    }
}

extern double iterate_product(double, double, int64_t, int64_t *);
extern double relax(double, double, double, int64_t);

static void check_fp_cycles(void) {
    // The first sequence has period 16. Iteration 20 matches iteration 4,
    // so a tail of at least two steps can resume from iteration 6.
    double seed = 0.5194965911760729, factor = 3.535107499999996;
    double x = seed, y = 23.25;
    for (int64_t n = 0; n <= 512; ++n) {
        int64_t count = -1;
        double actual = iterate_product(seed, factor, n, &count);
        assert(count == n && memcmp(&actual, &x, sizeof x) == 0);
        assert(relax(23.25, 0.125, 19.1, n) == y);
        x = (factor * x) * (1.0 - x);
        y = fma(0.125, 19.1 - y, y);
    }
}

extern uint32_t update_size(uint64_t);
extern uint32_t observe_update(uint64_t);
extern uint64_t read_if_entered(const uint64_t *, uint64_t);

static _Alignas(16) uint32_t header[8];

uint64_t w_array_zeros(uint64_t width, uint64_t n) {
    assert(width == 64);
    header[1] = (uint32_t)n;
    return (uintptr_t)header;
}

void change_header(void) {
    header[1]++;
}

extern uint64_t forward_value(uint64_t);
extern uint64_t nested_seed(uint64_t);

static uint64_t adjusted_seed(uint64_t n) {
    uint64_t value = n == 0 ? 7 : (n * 127) ^ 47;
    return (value + n) * 37;
}

int main(void) {
    for (uint64_t i = 0; i < 100; ++i)
        assert(forward_value(i) == (i < 19 ? i * 13 : ((53 - i) ^ 57)) + 11);
    assert(update_size(5) == 14 && header[1] == 15);
    assert(observe_update(5) == 14 && header[1] == 15);
    const uint64_t value = 7;
    assert(read_if_entered(NULL, 0) == 0 && read_if_entered(&value, 5) == 35);
    for (uint64_t i = 0; i < 100; ++i)
        assert(nested_seed(i) == adjusted_seed(i) - adjusted_seed(i - 1));
    check_fp_cycles();
    /* The read can be inside the fill, outside, or through a shifted alias. */
    for (int shift = -1; shift <= 1; ++shift) {
        for (int start = -4; start <= 28; ++start) {
            uint64_t data[56], expected[56], sum = 7;
            for (int i = 0; i < 56; ++i) data[i] = expected[i] = (uint64_t)i + 99;
            for (int r = 0; r < 12; ++r) {
                for (int i = 0; i < 24; ++i) expected[10 + i] = (uint64_t)((71 * i) ^ r);
                sum += expected[8 + shift + start + r];
            }
            assert(repeat_fill(data + 8, data + 8 + shift, 2, start) == sum);
            assert(memcmp(data, expected, sizeof(data)) == 0);
        }
    }

    const uint8_t needles[] = {0x80, 0xff, 0x00, 0xff, 0x01};
    assert(find_byte(NULL, 0, 0) == 0);
    assert(find_byte(needles, 5, 0x80) == 0);
    assert(find_byte(needles, 5, 0xff) == 1);
    assert(find_byte(needles, 5, 0x01) == 4);
    assert(find_byte(needles, 3, 0x01) == 3);
    assert(find_byte(needles, 5, 0x7f) == 5);

    for (uint64_t i = 0; i < 64; ++i) {
        uint64_t x = step_word(i);
        assert(fp_chain(i, 0.25) == 0.25 + i * 3.0);
        assert(call_chain(i, (double)i) == x + step_word(x) + 11 * i + 2);
    }
    check_series();
    check_leaf();
    check_half();
    /* Separate rounding would produce zero in both cases. */
    assert(fma_f64(1.0 + 0x1p-27, 1.0 - 0x1p-27, -1.0) == -0x1p-54);
    assert(fma_f32(1.0f + 0x1p-13f, 1.0f - 0x1p-13f, -1.0f) == -0x1p-26f);
    check_motion();
    check_triangle();
    check_paired_norm();
    check_maps();
    alarm(30);  /* Bound retries if the generated loop stops making progress. */
    pthread_t threads[THREADS];
    uint64_t sums[THREADS], total = 0;
    for (int i = 0; i < THREADS; i++)
        assert(!pthread_create(&threads[i], NULL, increment, &sums[i]));
    for (int i = 0; i < THREADS; i++) {
        assert(!pthread_join(threads[i], NULL));
        total += sums[i];
    }
    assert(count == THREADS * ITERATIONS && count == replaced);
    assert(total == count * (count - 1) / 2 && parity == 0);
    assert(replace64(&count, 0, 1) == THREADS * ITERATIONS);
    assert(replace64(&count, THREADS * ITERATIONS, 42) == THREADS * ITERATIONS);
    assert(count == 42 && toggle(&count, 3) == 42 && count == 41);
    uint32_t word = 0xf0;
    assert(set_bits(&word, 0x0f) == 0xf0 && keep_bits(&word, 0x55) == 0xff && word == 0x55);
    uint16_t halves[] = {0xffff, 0xaaaa};
    assert(exchange16(halves, 123) == 0xffff && halves[0] == 123 && halves[1] == 0xaaaa);
    uint8_t bytes[] = {2, 99};
    assert(subtract8(bytes, 3) == 2 && bytes[0] == 255 && bytes[1] == 99);

    assert(!pthread_create(&threads[0], NULL, send_messages, NULL));
    for (uint32_t i = 1; i <= ITERATIONS; i++)
        assert(receive(message) == i);
    assert(!pthread_join(threads[0], NULL));

    float values[] = {71.0f, 0.0f, -23.0f};
    put_float(&values[1], 1.1);
    assert(values[0] == 71.0f && values[1] == 1.1f && values[2] == -23.0f);
    assert(get_float(&values[1]) == (double)1.1f);
    assert(compute(1.25f, 2.5f) == 2.8125f);
    assert(convert(-16777217) == -16777216);
    assert(select_slots(0) == 13 && select_slots(1) == 38);
    assert(narrow_quotient(-127, 3) == -42 && narrow_quotient(90, -7) == -12);
    assert(narrow_remainder(-32767, 3) == -1 && narrow_remainder(90, -7) == 6);
    uint64_t wide[2] = {0, 0};
    choose_wide(wide, -77, 1);
    assert(wide[0] == (uint64_t)-77 && wide[1] == UINT64_MAX);
    choose_wide(wide, -77, 0);
    assert(wide[0] == UINT16_MAX && wide[1] == 0);

    assert(switch_join(7) == 14 && switch_join(9) == 19 && switch_join(0) == -1);
    assert(sum_before(-1) == -1 && sum_before(0) == 0);
    assert(sum_before(1) == 0 && sum_before(101) == 5050);
    uint64_t neighbors[] = {7, 11, 13, 17};
    assert(replace_neighbor(neighbors, 1, 2) == 13 && neighbors[2] == 17);
    assert(replace_neighbor(neighbors, UINT64_C(0x8000000000000000), UINT64_C(0x8000000000000001)) == 7);
    assert(neighbors[0] == 11 && neighbors[1] == 11 && neighbors[3] == 17);
    double previous[] = {2.0, -3.5, 1.25};
    assert(replace_previous(previous + 2, 7.75) == -3.5);
    assert(previous[0] == 2.0 && previous[1] == 7.75 && previous[2] == 1.25);
    const uint64_t bits[] = {0, UINT64_C(0x8000000000000000), UINT64_C(0x7ff800000000cafe), 1};
    uint64_t dest[4] = {0};
    for (int i = 0; i < 4; i++) {
        double returned = copy_bits(dest + 1, bits + 1, i - 1, 2 - i);
        assert(memcmp(&returned, &bits[i], sizeof returned) == 0 && dest[3 - i] == bits[i]);
    }
    assert(multiply_both(4, 7, 3) == 10);
    assert(multiply_both(UINT64_MAX, 3, 5) == UINT64_MAX - 12);
    assert(stop_at(0, 0) == 0 && stop_at(10, 11) == 10);
    assert(stop_at(10, 0) == -1 && stop_at(10, 9) == -10);
    assert(scaled_square(-1.5) == 0.75 && isnan(scaled_square(NAN)));
    for (uint64_t k = 0; k < 16; ++k) {
        uint64_t slots[6];
        rotate_slots(slots, k);
        for (uint64_t j = 0; j < 3; ++j) assert(slots[j] == 1 + (k + j) % 3);
        assert(slots[3] == 4 + k % 2 && slots[4] == 5 - k % 2);
        assert(slots[5] == (k ? 1 + (k - 1) % 3 : 0));
    }
    const uint16_t halfwords[] = {0, 32767, 32768, 65518, 65519, 65535};
    for (uint64_t k = 0; k < sizeof(halfwords) / sizeof(halfwords[0]); ++k) {
        uint64_t wide_element[] = {UINT64_MAX, UINT64_MAX};
        widen_element(wide_element, halfwords, k);
        assert(wide_element[0] == halfwords[k] && wide_element[1] == 0);
        assert(signed_test(halfwords, k) == ((int16_t)halfwords[k] < -17));
    }
    assert(rotate_sum(2.0, 5.0, 0) == -5.0);
    assert(rotate_sum(2.0, 5.0, 3) == 16.0);
    assert(rotate_sum(2.0, 5.0, 4) == 23.0);
    assert(rotate_sum(NAN, 5.0, 1) == -1.0);
    assert(weighted_distance(3, 7) == 29 && weighted_distance(7, 3) == 29);
    assert(weighted_distance(2, 2) == 6);
    assert(weighted_distance(0, UINT64_MAX) == UINT64_MAX - 4);
    assert(load_or_zero(NULL) == 0 && load_or_zero(wide) == UINT16_MAX);
    assert(shared_arm(2) == 3 && shared_arm(5) == 5 && shared_arm(7) == 8);

    const double bounds[] = {-INFINITY, -1.0, 0.0, 1.5, 7.5, 14.0, INFINITY, NAN};
    for (size_t k = 0; k < sizeof(bounds) / sizeof(bounds[0]); ++k) {
        uint64_t count = (UINT64_MAX * 127) ^ 47;
        for (int i = 0; i < 12; ++i) {
            double v = i - 1.5;
            for (int j = 0; j < 13 && !(v > bounds[k]); ++j, v += 1.5) ++count;
        }
        assert(search_count(-1.5, bounds[k], UINT64_MAX) == count + 12);
    }

    uint64_t samples[19];
    for (int k = 0; k < 19; k++) samples[k] = UINT64_MAX - k * 7;
    const int64_t signed_values[] = {INT64_MIN, INT64_MIN + 1, -17, -16, -8, -7, -1, 0, 1, 7, 8, 15, 16, INT64_MAX};
    for (size_t i = 0; i < sizeof(signed_values) / sizeof(*signed_values); ++i) {
        int64_t x = signed_values[i];
        assert(magnitude64((uint64_t)x) == (x < 0 ? 0 - (uint64_t)x : (uint64_t)x));
        assert(exact_step(x) == (x % 8 == 0 ? (uint64_t)(x / 8) : (uint64_t)x * 5 + 1));
        assert(recompute((uint64_t)x) == ((uint64_t)x + 36) * 2 + 73);
    }
    for (uint64_t i = 0; i <= UINT16_MAX; ++i) {
        uint64_t x = i | UINT64_C(0xfedcba9800000000);
        assert(magnitude1(x) == (i & 1));
        assert(magnitude8(x) == ((i & 128) ? (-i & 255) : (i & 255)));
        assert(magnitude16(x) == ((i & 32768) ? (65536 - i) : i));
    }
    assert(magnitude32(UINT64_C(0x1234567880000000)) == UINT64_C(0x80000000));
    assert(magnitude32(UINT64_MAX) == 1);
    assert(magnitude32(UINT64_C(0xffffffff7fffffff)) == INT32_MAX);
    uint64_t expected_count = 31;
    for (uint64_t i = 1; i <= 128; i++) {
        uint64_t y = 0;
        for (uint64_t x = i; x > 0; x--) y = (x ^ y) + i;
        expected_count += y;
    }
    assert(sum_countdowns(31) == expected_count);

    assert(repeat_header(NULL, 0, 41, NULL) == 41);
    const uint64_t *slots = samples + 1;
    const int32_t first = -1;
    assert(repeat_xor(NULL, -1, 41, 0) == 41 && repeat_sum(NULL, 0, 41, 0) == 41);
    for (uint64_t n = 28; n <= 71; ++n) {
        uint64_t sum = 41, bits = 41;
        for (uint64_t r = 0; r < n; ++r) {
            for (int k = 0; k < 19; k++) {
                sum += samples[k] + r;
                bits ^= samples[k] + r;
            }
        }
        assert(repeat_xor(samples + 1, n, 41, -1) == (bits ^ n));
        assert(repeat_header(&slots, n, 41, &first) == (bits ^ n));
        assert(repeat_sum(samples + 1, n, 41, -1) == (sum ^ n));
    }

    uint32_t sequence[84] = {0};
    uint64_t state = UINT64_MAX;
    uint64_t end = series(sequence + 3, state, -1);
    state = (state * 127) ^ 47;
    for (int i = 0; i < 80; ++i) {
        state = (state * -34567 + 983) & 131071;
        assert(sequence[i + 2] == state);
    }
    assert(end == (state ^ 80));
    assert(sequence[1] == 0 && sequence[82] == 0);

    assert(pair_check(-1, 1, 13) && pair_check(8, 2, UINT64_MAX) && !pair_check(8, 2, 13));
    for (uint64_t limit = 0; limit < 67; ++limit) {
        uint64_t sum = 43;
        for (uint64_t i = 1; i <= 128; ++i) {
            uint64_t y = 991;
            for (uint64_t x = (i ^ y) & 63; x > limit; --x) y = (x ^ y) + i;
            sum += y;
        }
        assert(sum_steps(991, limit, 43) == (sum ^ 129));
    }

    assert(bounded_product(UINT64_MAX) == ((32767 * UINT64_C(4294967295)) ^ 32768));
    assert(bounded_product(0) == 32768);

    const uint64_t factor = UINT64_C(0xab739083f13b760e);
    assert(advance(-1, 25, factor, 7) == 25);
    for (int64_t n = 0; n < 260; ++n) {
        uint64_t x = 25;
        for (int64_t i = 0; i < n; ++i) x = factor * x + 7;
        assert(advance(n, 25, factor, 7) == (x ^ (uint64_t)n));
    }

    const uint64_t seed = UINT64_C(0x9382baae33231122);
    assert(fill_range(NULL, 1, -1, 7) == 0 && fold_range(NULL, 0, 3, seed) == seed);
    for (uint64_t n = 0; n <= 65; n++) {
        uint64_t buf[67], expected = seed;
        buf[0] = buf[n + 1] = 42;
        assert(fill_range(buf, 1, n, 7) == n);
        assert(buf[0] == 42 && buf[n + 1] == 42);
        for (uint64_t i = 0; i < n; i++) {
            assert(buf[i + 1] == 7 - 17 * i);
            expected ^= buf[i + 1] + 33;
        }
        assert(fold_range(buf + 1, n, 33, seed) == expected + n);
    }
    return 0;
}
