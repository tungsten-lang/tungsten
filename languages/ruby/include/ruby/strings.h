#pragma once
#include <unistd.h>
#include <stdio.h>
#define RSTRING_LENINT(v) ((int)RSTRING_LEN(v))
#define CHR2FIX(x) INT2FIX((unsigned char)(x))
#define ST2FIX(x) LONG2FIX(x)
#define PRINTF_ARGS(decl, fmt, args) decl
#define PRIsVALUE "V"
#define SafeStringValue StringValue
#define rb_utf8_str_new_static rb_utf8_str_new
#define rb_usascii_str_new_lit(s) rb_usascii_str_new(s, sizeof(s)-1)
#define rb_str_buf_new2 rb_str_new_cstr
#define rb_str_new3 rb_str_dup
#define rb_str_cat2 rb_str_cat_cstr
#define rb_str_buf_cat rb_str_cat
#define rb_str_buf_append rb_str_append
#define rb_str_set_len rb_str_resize
static inline VALUE rb_String(VALUE v) { return rb_funcall(rb_mKernel, rb_intern("String"), 1, v); }
static inline VALUE rb_str_to_str(VALUE v) { return rb_string_value(&v); }
static inline VALUE rb_str_buf_new(long n) { return tungsten_ruby_request("str_buf", Qnil, NULL, n, NULL, 0); }
static inline VALUE rb_str_tmp_new(long n) { return tungsten_ruby_request("str_tmp", Qnil, NULL, n, NULL, 0); }
static inline VALUE rb_obj_reveal(VALUE v, VALUE klass) { return tungsten_ruby_request("reveal", v, NULL, 0, NULL, klass); }
static inline size_t rb_str_capacity(VALUE v) { return tungsten_ruby_request("str_capacity", v, NULL, 0, NULL, 0); }
static inline void rb_str_modify_expand(VALUE v, long n) { tungsten_ruby_request("str_modify", v, NULL, n, NULL, 0); }
static inline void rb_str_modify(VALUE v) { rb_str_modify_expand(v, 0); }
static inline VALUE rb_str_resize(VALUE v, long n) { return tungsten_ruby_request("str_resize", v, NULL, n, NULL, 0); }
static inline void rb_str_free(VALUE v) { rb_str_resize(v, 0); }
static inline VALUE rb_str_locktmp(VALUE v) { return tungsten_ruby_request("str_lock", v, NULL, 0, NULL, 0); }
static inline VALUE rb_str_unlocktmp(VALUE v) { return tungsten_ruby_request("str_unlock", v, NULL, 0, NULL, 0); }
static inline VALUE rb_str_new5(VALUE str, const char *bytes, long size) {
    return tungsten_ruby_request("str_like", str, NULL, 0, NULL, rb_str_new(bytes, size));
}
static inline VALUE rb_str_dup(VALUE str) { return rb_obj_dup(str); }
static inline VALUE rb_str_new4(VALUE str) { return RB_OBJ_FROZEN(str) ? str : rb_obj_freeze(rb_str_dup(str)); }
static inline VALUE rb_str_freeze(VALUE str) { return rb_obj_freeze(str); }
static inline VALUE rb_str_intern(VALUE str) { return rb_to_symbol(str); }
static inline VALUE rb_str_to_interned_str(VALUE str) {
    return tungsten_ruby_request("str_interned", str, NULL, 0, NULL, 0);
}
static inline VALUE rb_enc_interned_str(const char *s, long n, rb_encoding *enc) {
    return rb_str_to_interned_str(rb_enc_str_new(s, n, enc));
}
static inline VALUE rb_enc_interned_str_cstr(const char *s, rb_encoding *enc) {
    return rb_enc_interned_str(s, strlen(s), enc);
}
static inline VALUE rb_usascii_str_new(const char *s, long n) { return rb_enc_str_new(s, n, rb_usascii_encoding()); }
static inline VALUE rb_usascii_str_new_cstr(const char *s) { return rb_usascii_str_new(s, strlen(s)); }
static inline VALUE rb_str_inspect(VALUE str) { return rb_inspect(str); }
static inline VALUE rb_str_length(VALUE str) { return rb_funcall(str, rb_intern("length"), 0); }
static inline long rb_str_strlen(VALUE str) { return NUM2LONG(rb_str_length(str)); }
static inline st_index_t rb_str_hash(VALUE str) { return (st_index_t)FIX2LONG(rb_hash(str)); }
static inline VALUE rb_str_equal(VALUE a, VALUE b) { return rb_funcall(a, rb_intern("=="), 1, b); }
static inline int rb_str_cmp(VALUE a, VALUE b) { return NUM2INT(rb_funcall(a, rb_intern("<=>"), 1, b)); }
static inline VALUE rb_str_plus(VALUE a, VALUE b) { return rb_funcall(a, rb_intern("+"), 1, b); }
static inline VALUE rb_str_times(VALUE a, VALUE b) { return rb_funcall(a, rb_intern("*"), 1, b); }
static inline VALUE rb_str_append(VALUE str, VALUE other) {
    return rb_funcall(str, rb_intern("<<"), 1, StringValue(other));
}
static inline VALUE rb_enc_str_buf_cat(VALUE str, const char *s, long n, rb_encoding *enc) {
    return rb_str_append(str, rb_enc_str_new(s, n, enc));
}
static inline VALUE rb_str_cat(VALUE str, const char *s, long n) { return rb_enc_str_buf_cat(str, s, n, rb_enc_get(str)); }
static inline VALUE rb_str_cat_cstr(VALUE str, const char *s) { return rb_str_cat(str, s, strlen(s)); }
static inline VALUE rb_str_subseq(VALUE str, long pos, long n) {
    return rb_funcall(str, rb_intern("byteslice"), 2, LONG2NUM(pos), LONG2NUM(n));
}
static inline VALUE rb_str_substr(VALUE str, long pos, long n) {
    return rb_funcall(str, rb_intern("[]"), 2, LONG2NUM(pos), LONG2NUM(n));
}
static inline VALUE rb_str_drop_bytes(VALUE str, long n) {
    long size = RSTRING_LEN(str);
    VALUE tail = rb_str_subseq(str, n > size ? size : n, size);
    return rb_funcall(str, rb_intern("replace"), 1, tail);
}
static inline void rb_str_update(VALUE str, long pos, long n, VALUE other) {
    rb_funcall(str, rb_intern("[]="), 3, LONG2NUM(pos), LONG2NUM(n), other);
}
static inline VALUE rb_str_split(VALUE str, const char *sep) {
    return rb_funcall(str, rb_intern("split"), 1, rb_str_new_cstr(sep));
}
static inline VALUE rb_str2inum(VALUE str, int base) {
    return base ? rb_funcall(str, rb_intern("to_i"), 1, INT2NUM(base)) : rb_Integer(str);
}
static inline VALUE rb_cstr2inum(const char *s, int base) { return rb_str2inum(rb_str_new_cstr(s), base); }
static inline VALUE rb_cstr_to_inum(const char *s, int base, int check) {
    VALUE str = rb_str_new_cstr(s);
    return check ? rb_funcall(rb_mKernel, rb_intern("Integer"), 2, str, INT2NUM(base))
                 : rb_funcall(str, rb_intern("to_i"), 1, INT2NUM(base));
}

static inline VALUE rb_str_encode(VALUE str, VALUE enc, int flags, VALUE opts) {
    VALUE pair[] = {Qnil, enc};
    return tungsten_ruby_request("str_encode", str, NULL, flags, pair, opts);
}
static inline VALUE rb_str_conv_enc_opts(VALUE str, rb_encoding *src, rb_encoding *dst, int flags, VALUE opts) {
    VALUE pair[] = {rb_enc_from_encoding(src), rb_enc_from_encoding(dst)};
    return tungsten_ruby_request("str_convert", str, NULL, flags, pair, opts);
}
static inline VALUE rb_str_conv_enc(VALUE str, rb_encoding *src, rb_encoding *dst) {
    return rb_str_conv_enc_opts(str, src, dst, 0, Qnil);
}
static inline VALUE rb_str_export_to_enc(VALUE str, rb_encoding *enc) { return rb_str_conv_enc(str, NULL, enc); }
static inline VALUE rb_str_export(VALUE str) { return rb_str_export_to_enc(str, rb_default_external_encoding()); }
static inline VALUE rb_str_export_locale(VALUE str) { return rb_str_export_to_enc(str, rb_locale_encoding()); }
static inline VALUE rb_external_str_new_with_enc(const char *s, long size, rb_encoding *enc) {
    VALUE str = rb_enc_str_new(s, size, enc);
    if (enc == rb_usascii_encoding() && !rb_enc_str_asciionly_p(str)) return rb_enc_associate(str, rb_ascii8bit_encoding());
    return rb_str_export_to_enc(str, rb_default_internal_encoding());
}
static inline VALUE rb_external_str_new(const char *s, long size) {
    return rb_external_str_new_with_enc(s, size, rb_default_external_encoding());
}
static inline VALUE rb_external_str_new_cstr(const char *s) { return rb_external_str_new(s, strlen(s)); }
static inline VALUE rb_locale_str_new(const char *s, long size) {
    return rb_external_str_new_with_enc(s, size, rb_locale_encoding());
}
static inline VALUE rb_locale_str_new_cstr(const char *s) { return rb_locale_str_new(s, strlen(s)); }
NORETURN(static inline void rb_syserr_fail(int err, const char *msg)) { rb_exc_raise(rb_syserr_new(err, msg)); }
#ifdef __cplusplus
extern "C" {
#endif
VALUE rb_vsprintf(const char *fmt, va_list args);
VALUE rb_sprintf(const char *fmt, ...);
VALUE rb_str_catf(VALUE str, const char *fmt, ...);
#ifdef __cplusplus
}
#endif
static inline VALUE rb_str_vcatf(VALUE str, const char *fmt, va_list args) {
    return rb_str_append(str, rb_vsprintf(fmt, args));
}
