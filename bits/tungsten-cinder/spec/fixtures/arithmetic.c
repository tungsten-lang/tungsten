// Direct calls to the portable runtime bodies extracted by test-cinder.sh.
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint64_t Word;
typedef __uint128_t Wide;
extern Word fft_gold_add(Word, Word), fft_gold_sub(Word, Word), fft_gold_mul(Word, Word);
extern Word fft_choose_b_ok(Word, Word);
extern Word bdiv_invert_v4(Word, Word);
extern Word bdiv_qr_preinv(Word, Word, Word, Word, Word);
extern Word bdiv_udiv_qr_3by2(Word, Word, Word, Word, Word, Word, Word, Word);
extern Word bdiv_mod_fold8_step(Word, Word, Word, Word, Word, Word);
typedef Word Row(Word, Word, Word, Word, Word, Word, Word, Word, Word, Word);
extern Row bc_sgemm_row, bc_dgemm_row;

static Word random_word(void) {
    static Word state = 983763;
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
}

static Word bits(double x) {
    Word u;
    memcpy(&u, &x, sizeof u);
    return u;
}

// Independent restoring division. The high two words start below
// the normalized divisor, so the quotient fits in one word.
static Word divide_word(Wide *r, Word low, Wide divisor) {
    Word q = 0;
    for (int bit = 63; bit >= 0; --bit) {
        Word carry = *r >> 127;
        *r = (*r << 1) | ((low >> bit) & 1);
        if (carry || *r >= divisor) {
            *r -= divisor;
            q |= UINT64_C(1) << bit;
        }
    }
    return q;
}

static void limbs(void) {
    const Word prime = UINT64_C(0xffffffff00000001);
    const Word edge[] = {0, 1, 2, prime - 1, prime, UINT64_MAX - 1, UINT64_MAX};
    for (Word width = 8; width <= 24; ++width) {
        Word digit = (UINT64_C(1) << width) - 1;
        Word last = (prime - 1) / (digit * digit);
        assert(fft_choose_b_ok(last - 1, width));
        assert(fft_choose_b_ok(last, width));
        assert(!fft_choose_b_ok(last + 1, width));
        assert(!fft_choose_b_ok(UINT64_MAX, width));
    }
    Word hash = 17;
    for (int i = 0; i < 4096; i++) {
        Word a = i < 49 ? edge[i / 7] : random_word();
        Word b = i < 49 ? edge[i % 7] : random_word();
        Word x = a % prime, y = b % prime;
        assert(fft_gold_add(x, y) == ((Wide)x + y) % prime);
        assert(fft_gold_sub(x, y) == ((Wide)x + prime - y) % prime);
        assert(fft_gold_mul(x, y) == (Wide)x * y % prime);

        Word d = b | (UINT64_C(1) << 63), inv = (~(Wide)0) / d;
        assert(bdiv_invert_v4(a, d) == a - (Word)(((Wide)a * d + d) >> 64) - d);
        Word h = a % d, l = random_word(), r, rh, rl;
        Wide num = ((Wide)h << 64) | l;
        Word q = bdiv_qr_preinv(h, l, d, inv, (Word)&r);
        assert(q == num / d && r == num % d);

        // The reciprocal is floor((2^192 - 1) / divisor) - 2^64.
        Wide divisor = ((Wide)d << 64) | b;
        Wide remainder = ~(Wide)0 - divisor;
        Word reciprocal = divide_word(&remainder, UINT64_MAX, divisor);
        Word low = random_word();
        remainder = num;
        Word expected = divide_word(&remainder, low, divisor);
        q = bdiv_udiv_qr_3by2(h, l, low, d, b, reciprocal, (Word)&rh, (Word)&rl);
        assert(q == expected && rh == (Word)(remainder >> 64) && rl == (Word)remainder);
        hash = ((hash * 131 + q) * 131 + rh) * 131 + rl;
        Word p[8], powers[8], power = 1, rem = h;
        for (int j = 0; j < 8; j++) {
            p[j] = random_word();
            powers[j] = power = ((Wide)power << 64) % d;
        }
        for (int j = 7; j >= 0; j--) rem = (((Wide)rem << 64) | p[j]) % d;
        assert(bdiv_mod_fold8_step(h, power, (Word)p, (Word)powers, d, inv) == rem);
    }
    printf("3by2 %016llx\n", (unsigned long long)hash);
}

static double sample(void) {
    return (int32_t)random_word() / 2147483651.0;
}

static void rows(void) {
    enum { N = 35, K = 9 };
    double a[K * 2], b[K * N], c[N + 1];
    float af[K * 2], bf[K * N], cf[N + 1];
    for (int i = 0; i < K * 2; i++) af[i] = a[i] = sample();
    for (int i = 0; i < K * N; i++) bf[i] = b[i] = sample();
    for (int t = 0; t < 4; t++) {
        int astep = 1 + (t & 1), bstep = t & 2 ? 1 : N, bcol = t & 2 ? K : 1;
        for (int k = 0; k <= K; k++) {
            for (int n = 0; n <= N; n++) {
                double alpha = -0.75, beta = k & 2 ? 0.625 : -0.0;
                double ref[N + 1];
                float ref_f[N + 1];
                for (int j = 0; j <= N; j++) {
                    ref[j] = c[j] = beta ? sample() : NAN;
                    ref_f[j] = cf[j] = c[j];
                    if (j >= n) continue;
                    double acc = 0;
                    float acc_f = 0;
                    for (int p = 0; p < k; p++) {
                        int x = p * astep, y = p * bstep + j * bcol;
                        acc = fma(a[x], b[y], acc);
                        acc_f = (float)fma((double)af[x], (double)bf[y], acc_f);
                    }
                    volatile double scaled = alpha * acc, scaled_f = alpha * acc_f;
                    volatile double old = beta * c[j], old_f = beta * cf[j];
                    ref[j] = beta ? scaled + old : scaled;
                    ref_f[j] = (float)(beta ? scaled_f + old_f : scaled_f);
                }
                bc_dgemm_row((Word)a, (Word)b, (Word)c, n, k, astep, bstep, bcol, bits(alpha), bits(beta));
                bc_sgemm_row((Word)af, (Word)bf, (Word)cf, n, k, astep, bstep, bcol, bits(alpha), bits(beta));
                assert(!memcmp(c, ref, sizeof c));
                assert(!memcmp(cf, ref_f, sizeof cf));
            }
        }
    }

    // The store to column j feeds the next dot. Both possible input
    // overlaps must retain scalar order, even across stripe boundaries.
    double x[N + 1], one = 1;
    for (int i = 0; i <= N; i++) x[i] = i + 1;
    bc_dgemm_row((Word)&one, (Word)x, (Word)(x + 1), N, 1, 1, N, 1, bits(1), bits(0));
    for (int i = 1; i <= N; i++) assert(x[i] == 1);
    bc_dgemm_row((Word)x, (Word)x, (Word)x, N, 1, 1, N, 1, bits(2), bits(0));
    assert(x[0] == 2);
    for (int i = 1; i < N; i++) assert(x[i] == 4);
}

int main(void) {
    limbs();
    rows();
}
