#pragma once
#define LONG_LONG long long
#define RUBY_EXTERN extern
#define LL2NUM(v) LONG2NUM(v)
#define DBL2NUM(v) rb_float_new(v)
#define NUM2DBL(v) RFLOAT_VALUE(v)
#define NUM2SHORT(v) ((short)tungsten_ruby_request("short", (v), NULL, 0, NULL, 0))
#define NUM2ULONG(v) ((unsigned long)tungsten_ruby_request("ulong", (v), NULL, 0, NULL, 0))
#define NUM2CHR(v) ((char)tungsten_ruby_request("char", (v), NULL, 0, NULL, 0))
#define NUM2LL(v) ((long long)NUM2LONG(v))
#define NUM2ULL(v) ((unsigned long long)NUM2ULONG(v))
#define NUM2SSIZET(v) ((ssize_t)NUM2LONG(v))
#define NUM2SIZET(v) ((size_t)NUM2ULONG(v))
#define NUM2TIMET(v) ((time_t)NUM2LONG(v))
#define TIMET2NUM(v) LONG2NUM(v)
#define rb_uint2inum(v) ULONG2NUM(v)
#define rb_ll2inum(v) LL2NUM(v)
#define rb_ull2inum(v) ULL2NUM(v)
#define rb_big2long(v) NUM2LONG(v)
#define rb_big2ll(v) NUM2LL(v)
#define rb_big2ulong(v) NUM2ULONG(v)
#define rb_big2dbl(v) NUM2DBL(v)
static inline VALUE rb_Integer(VALUE n) { return rb_funcall(rb_mKernel, rb_intern("Integer"), 1, n); }
static inline VALUE rb_dbl2big(double n) { return rb_Integer(DBL2NUM(n)); }
static inline VALUE rb_big2str(VALUE n, int base) { return rb_funcall(n, rb_intern("to_s"), 1, INT2NUM(base)); }
static inline VALUE rb_big_cmp(VALUE x, VALUE y) { return rb_funcall(x, rb_intern("<=>"), 1, y); }
#define RBIGNUM_SIGN(v) RTEST(rb_funcall((v), rb_intern(">="), 1, INT2FIX(0)))
static inline void rb_num_zerodiv(void) { tungsten_ruby_request("zerodiv", Qnil, NULL, 0, NULL, 0); }
static inline int rb_cmpint(VALUE val, VALUE x, VALUE y) {
    return (int)tungsten_ruby_request("cmpint", val, NULL, 0, &x, y);
}
static inline VALUE rb_num_coerce_bin(VALUE x, VALUE y, ID op) {
    return tungsten_ruby_request("coerce_bin", x, NULL, 0, &y, op);
}
static inline VALUE rb_num_coerce_cmp(VALUE x, VALUE y, ID op) {
    return tungsten_ruby_request("coerce_cmp", x, NULL, 0, &y, op);
}
static inline VALUE rb_num_coerce_relop(VALUE x, VALUE y, ID op) {
    return tungsten_ruby_request("coerce_relop", x, NULL, 0, &y, op);
}
static inline size_t rb_absint_size(VALUE n, int *leading) {
    size_t bits = tungsten_ruby_request("abs_bits", n, NULL, 0, NULL, 0);
    if (leading) *leading = (int)((8 - bits % 8) % 8);
    return (bits + 7) / 8;
}
static inline int rb_absint_singlebit_p(VALUE n) {
    return (int)tungsten_ruby_request("singlebit", n, NULL, 0, NULL, 0);
}
#define INTEGER_PACK_MSWORD_FIRST 1
#define INTEGER_PACK_LSWORD_FIRST 2
#define INTEGER_PACK_MSBYTE_FIRST 16
#define INTEGER_PACK_LSBYTE_FIRST 32
#define INTEGER_PACK_NATIVE_BYTE_ORDER 64
#define INTEGER_PACK_2COMP 128
#define INTEGER_PACK_FORCE_BIGNUM 256
#define INTEGER_PACK_NEGATIVE 512
#define INTEGER_PACK_FORCE_GENERIC_IMPLEMENTATION 1024
#define INTEGER_PACK_BIG_ENDIAN (INTEGER_PACK_MSWORD_FIRST | INTEGER_PACK_MSBYTE_FIRST)
#define INTEGER_PACK_LITTLE_ENDIAN (INTEGER_PACK_LSWORD_FIRST | INTEGER_PACK_LSBYTE_FIRST)
static inline int rb_integer_pack(VALUE n, void *buffer, size_t count, size_t size, size_t nails, int flags) {
#if __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
    if (flags & INTEGER_PACK_NATIVE_BYTE_ORDER)
        flags = (flags & ~INTEGER_PACK_NATIVE_BYTE_ORDER) | INTEGER_PACK_MSBYTE_FIRST;
#endif
    uintptr_t options[] = {count, size, nails, (uintptr_t)flags};
    return (int)tungsten_ruby_request("pack_integer", n, NULL, 0, buffer, (uintptr_t)options);
}
static inline void rb_big_pack(VALUE n, unsigned long *buffer, long count) {
    rb_integer_pack(n, buffer, count, sizeof(long), 0,
                    INTEGER_PACK_LSWORD_FIRST | INTEGER_PACK_NATIVE_BYTE_ORDER | INTEGER_PACK_2COMP);
}
#ifdef __cplusplus
extern "C"
#endif
VALUE rb_int_positive_pow(long x, unsigned long y);
