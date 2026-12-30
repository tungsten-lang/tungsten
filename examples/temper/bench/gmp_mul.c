#include <stdio.h>
#include <stdlib.h>
#include <gmp.h>

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    unsigned long k = strtoul(argv[1], NULL, 10);
    unsigned long reps = strtoul(argv[2], NULL, 10);
    unsigned long bits = 0;
    mpz_t a, b, c;
    mpz_inits(a, b, c, NULL);
    mpz_ui_pow_ui(a, 3, k * 1000 / 1585);
    mpz_ui_pow_ui(b, 7, k * 1000 / 2808);
    while (reps--) {
        mpz_mul(c, a, b);
        bits += mpz_sizeinbase(c, 2);
    }
#ifdef FULL_PRODUCT
    gmp_printf("%Zd\n", c);
#else
    printf("%lu\n", bits);
#endif
    mpz_clears(a, b, c, NULL);
    return 0;
}
