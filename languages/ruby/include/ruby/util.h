#pragma once
#include "ruby.h"
static inline double ruby_strtod(const char *s, char **end) { return strtod(s, end); }
static inline int rb_long2int(long n) {
    if (n < INT_MIN || n > INT_MAX) rb_raise(rb_eRangeError, "integer out of range");
    return (int)n;
}
static inline const char *rb_sourcefile(void) {
    VALUE path = tungsten_ruby_request("sourcefile", Qnil, NULL, 0, NULL, 0);
    return NIL_P(path) ? NULL : RSTRING_PTR(path);
}
static inline int rb_sourceline(void) { return (int)tungsten_ruby_request("sourceline", Qnil, NULL, 0, NULL, 0); }
NORETURN(static inline void rb_iter_break_value(VALUE value)) {
    tungsten_ruby_request("iter_break", value, NULL, 0, NULL, 0);
    __builtin_unreachable();
}
NORETURN(static inline void rb_iter_break(void)) { rb_iter_break_value(Qnil); }
static inline int rb_get_kwargs(VALUE hash, const ID *keys, int req, int opt, VALUE *out) {
    int count = req + (opt < 0 ? -opt - 1 : opt);
    int found = 0;
    for (int i = 0; i < count; ++i) {
        VALUE key = ID2SYM(keys[i]);
        VALUE v = NIL_P(hash) ? Qundef : rb_hash_lookup2(hash, key, Qundef);
        if (v == Qundef) {
            if (i < req) rb_raise(rb_eArgError, "missing keyword: %+" PRIsVALUE, key);
        } else {
            if (out) rb_hash_delete(hash, key);
            found++;
        }
        if (out) out[i] = v;
    }
    if (opt >= 0 && !NIL_P(hash) && NUM2INT(rb_hash_size(hash)) > (out ? 0 : found)) {
        VALUE remaining = rb_funcall(hash, rb_intern("keys"), 0);
        for (long i = 0; i < RARRAY_LEN(remaining); ++i) {
            VALUE key = rb_ary_entry(remaining, i);
            int j = 0;
            while (j < count && ID2SYM(keys[j]) != key) ++j;
            if (j == count) rb_raise(rb_eArgError, "unknown keyword: %+" PRIsVALUE, key);
        }
    }
    return found;
}
