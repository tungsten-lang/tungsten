#pragma once
#include "ruby.h"

static inline VALUE rb_reg_new(const char *s, long len, int flags) {
    return rb_funcall(rb_cRegexp, rb_intern("new"), 2, rb_str_new(s, len), INT2NUM(flags));
}
static inline VALUE rb_reg_regcomp(VALUE str) {
    return rb_funcall(rb_cRegexp, rb_intern("new"), 1, str);
}
static inline int rb_reg_options(VALUE re) {
    return NUM2INT(rb_funcall(re, rb_intern("options"), 0));
}
static inline VALUE rb_reg_nth_match(int n, VALUE match) {
    return NIL_P(match) ? Qnil : rb_funcall(match, rb_intern("[]"), 1, INT2NUM(n));
}
static inline VALUE rb_reg_match(VALUE re, VALUE obj) {
    return rb_funcall(re, rb_intern("=~"), 1, obj);
}
static inline VALUE rb_backref_get(void) {
    return tungsten_ruby_request("backref", Qnil, NULL, 0, NULL, 0);
}
static inline void rb_backref_set(VALUE val) {
    tungsten_ruby_request("set_backref", val, NULL, 0, NULL, 0);
}
static inline int rb_memcicmp(const void *left, const void *right, long size) {
    const unsigned char *a = (const unsigned char *)left, *b = (const unsigned char *)right;
    for (long i = 0; i < size; ++i) {
        int x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x += 'a' - 'A';
        if (y >= 'A' && y <= 'Z') y += 'a' - 'A';
        if (x != y) return x - y;
    }
    return 0;
}
