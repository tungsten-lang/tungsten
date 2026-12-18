#pragma once
#include "ruby.h"

typedef struct {
    VALUE object;
    int index;
    char name[64];
} rb_encoding;

static inline rb_encoding *rb_enc_from_index(int index) {
    static rb_encoding entries[256];
    if (index < 0 || index >= 256) return NULL;
    rb_encoding *enc = &entries[index];
    if (!enc->object) {
        VALUE obj = tungsten_ruby_request("encoding_at", Qnil, NULL, index, NULL, 0);
        if (NIL_P(obj)) return NULL;
        VALUE name = rb_funcall(obj, rb_intern("name"), 0);
        size_t length = RSTRING_LEN(name);
        if (length >= sizeof(enc->name)) rb_raise(rb_eArgError, "encoding name too long");
        memcpy(enc->name, RSTRING_PTR(name), length + 1);
        enc->index = index;
        enc->object = obj;
    }
    return enc;
}
static inline int rb_enc_to_index(rb_encoding *enc) { return enc ? enc->index : 0; }
static inline const char *rb_enc_name(rb_encoding *enc) { return enc->name; }
static inline VALUE rb_enc_from_encoding(rb_encoding *enc) { return enc ? enc->object : Qnil; }
static inline int rb_enc_get_index(VALUE v) {
    return (int)tungsten_ruby_request("encoding_id", v, NULL, 0, NULL, 0);
}
static inline rb_encoding *rb_enc_get(VALUE v) { return rb_enc_from_index(rb_enc_get_index(v)); }
static inline int rb_enc_find_index(const char *name) {
    return (int)tungsten_ruby_request("encoding_find", Qnil, name, 0, NULL, 0);
}
static inline rb_encoding *rb_enc_find(const char *name) {
    int index = rb_enc_find_index(name);
    return rb_enc_from_index(index < 0 ? 0 : index);
}
static inline rb_encoding *rb_to_encoding(VALUE value) {
    return rb_enc_get(rb_funcall(rb_cEncoding, rb_intern("find"), 1, value));
}
static inline VALUE rb_enc_associate_index(VALUE str, int index) {
    return tungsten_ruby_request("encoding_set", str, NULL, index, NULL, 0);
}
static inline VALUE rb_enc_associate(VALUE str, rb_encoding *enc) {
    return rb_enc_associate_index(str, rb_enc_to_index(enc));
}
static inline VALUE rb_enc_str_new(const char *bytes, long len, rb_encoding *enc) {
    return rb_enc_associate(rb_str_new(bytes, len), enc);
}
static inline VALUE rb_enc_str_new_cstr(const char *bytes, rb_encoding *enc) {
    return rb_enc_str_new(bytes, strlen(bytes), enc);
}
static inline VALUE rb_to_symbol(VALUE v) { return tungsten_ruby_request("to_symbol", v, NULL, 0, NULL, 0); }
static inline ID rb_intern_str(VALUE str) { return SYM2ID(rb_to_symbol(str)); }
static inline ID rb_intern3(const char *bytes, long len, rb_encoding *enc) {
    return rb_intern_str(rb_enc_str_new(bytes, len, enc));
}
static inline ID rb_intern2(const char *bytes, long len) { return rb_intern3(bytes, len, NULL); }
static inline VALUE rb_check_symbol_cstr(const char *bytes, long len, rb_encoding *enc) {
    return tungsten_ruby_request("check_symbol", rb_enc_str_new(bytes, len, enc), NULL, 0, NULL, 0);
}
#define rb_intern_const rb_intern
#define SYMBOL_P(v) ((int)tungsten_ruby_request("symbol?", (v), NULL, 0, NULL, 0))
static inline VALUE rb_sym2str(VALUE sym) { return rb_funcall(sym, rb_intern("name"), 0); }
static inline VALUE rb_id2str(ID id) { return id ? rb_sym2str(ID2SYM(id)) : Qfalse; }
static inline const char *rb_id2name(ID id) { return id ? RSTRING_PTR(rb_id2str(id)) : NULL; }
static inline int rb_is_const_id(ID id) { return id && tungsten_ruby_request("const_id", id, NULL, 0, NULL, 0); }
static inline int rb_is_class_id(ID id) { return id && !strncmp(rb_id2name(id), "@@", 2); }
static inline int rb_is_instance_id(ID id) {
    const char *name = rb_id2name(id);
    return name && name[0] == '@' && name[1] != '@';
}

#define RSTRING_END(v) (RSTRING_PTR(v) + RSTRING_LEN(v))
#define ENCODING_GET rb_enc_get_index
#define ENCODING_SET rb_enc_set_index
#define rb_enc_str_new_static rb_enc_str_new
#define ENC_CODERANGE_UNKNOWN 0
#define ENC_CODERANGE_7BIT 1
#define ENC_CODERANGE_VALID 2
#define ENC_CODERANGE_BROKEN 3
/* Code range is computed from the current bytes on every query. */
#define RB_ENC_CODERANGE_CLEAR(str) ((void)(str))
#define ENC_CODERANGE_ASCIIONLY(str) rb_enc_str_asciionly_p(str)
#define MBCLEN_CHARFOUND_P(n) ((n) > 0)
#define ONIGENC_CODE_TO_MBC_MAXLEN 8
#define ONIGENC_GET_CASE_FOLD_CODES_MAX_NUM 24
#define ONIGENC_CASE_FOLD 1
typedef unsigned char OnigUChar;
static inline int rb_enc_alias(const char *name, const char *original) {
    return (int)tungsten_ruby_request("encoding_alias", Qnil, name, 0, original, 0);
}
static inline int rb_define_dummy_encoding(const char *name) {
    return (int)tungsten_ruby_request("encoding_dummy", Qnil, name, 0, NULL, 0);
}
static inline int rb_ascii8bit_encindex(void) { return 0; }
static inline int rb_utf8_encindex(void) { return 1; }
static inline int rb_usascii_encindex(void) { return 2; }
static inline int rb_locale_encindex(void) { return rb_enc_find_index("locale"); }
static inline int rb_filesystem_encindex(void) { return rb_enc_find_index("filesystem"); }
static inline rb_encoding *rb_ascii8bit_encoding(void) { return rb_enc_from_index(0); }
static inline rb_encoding *rb_utf8_encoding(void) { return rb_enc_from_index(1); }
static inline rb_encoding *rb_usascii_encoding(void) { return rb_enc_from_index(2); }
static inline rb_encoding *rb_locale_encoding(void) { return rb_enc_from_index(rb_locale_encindex()); }
static inline rb_encoding *rb_filesystem_encoding(void) { return rb_enc_from_index(rb_filesystem_encindex()); }
static inline rb_encoding *rb_default_internal_encoding(void) { return rb_enc_from_index(rb_enc_find_index("internal")); }
static inline rb_encoding *rb_default_external_encoding(void) { return rb_enc_find("external"); }
static inline int rb_to_encoding_index(VALUE v) { return rb_enc_to_index(rb_to_encoding(v)); }
static inline VALUE rb_obj_encoding(VALUE v) { return rb_enc_from_encoding(rb_enc_get(v)); }
static inline void rb_enc_set_index(VALUE v, int index) { rb_enc_associate_index(v, index); }
static inline void rb_enc_copy(VALUE dest, VALUE src) { rb_enc_set_index(dest, rb_enc_get_index(src)); }
static inline rb_encoding *rb_enc_compatible(VALUE a, VALUE b) {
    return rb_enc_get(rb_funcall(rb_cEncoding, rb_intern("compatible?"), 2, a, b));
}
static inline int rb_enc_str_asciionly_p(VALUE str) {
    return RTEST(rb_funcall(str, rb_intern("ascii_only?"), 0));
}
static inline int rb_enc_str_coderange(VALUE str) {
    if (rb_enc_str_asciionly_p(str)) return ENC_CODERANGE_7BIT;
    return RTEST(rb_funcall(str, rb_intern("valid_encoding?"), 0)) ? ENC_CODERANGE_VALID : ENC_CODERANGE_BROKEN;
}
static inline int rb_enc_isalnum(unsigned int c, rb_encoding *enc) {
    return (int)tungsten_ruby_request("encoding_alnum", enc->object, NULL, c, NULL, 0);
}
static inline int rb_enc_isspace(unsigned int c, rb_encoding *enc) {
    return (int)tungsten_ruby_request("encoding_space", enc->object, NULL, c, NULL, 0);
}
static inline VALUE tungsten_encoded_char(unsigned int c, rb_encoding *enc) {
    return tungsten_ruby_request("encoding_char", enc->object, NULL, c, NULL, 0);
}
static inline int rb_enc_codelen(unsigned int c, rb_encoding *enc) {
    return (int)RSTRING_LEN(tungsten_encoded_char(c, enc));
}
static inline int rb_enc_mbcput(unsigned int c, void *buf, rb_encoding *enc) {
    VALUE str = tungsten_encoded_char(c, enc);
    int n = (int)RSTRING_LEN(str);
    memcpy(buf, RSTRING_PTR(str), n);
    return n;
}
static inline int rb_uv_to_utf8(char *buf, unsigned long c) {
    if (c < 128) { buf[0] = (char)c; return 1; }
    if (c > 0x7fffffff) rb_raise(rb_eRangeError, "codepoint too large");
    int size = c < 0x800 ? 2 : c < 0x10000 ? 3 : c < 0x200000 ? 4 : c < 0x4000000 ? 5 : 6;
    for (int i = size - 1; i > 0; --i, c >>= 6) buf[i] = (char)(128 | (c & 63));
    buf[0] = (char)((256 - (256 >> size)) | c);
    return size;
}
static inline int rb_enc_precise_mbclen(const char *p, const char *end, rb_encoding *enc) {
    if (p >= end) return -2;
    unsigned char c = (unsigned char)*p;
    int n = 1;
    if (enc->index == 1 && c >= 128) {
        if (c < 194 || c > 244) return -1;
        n = c < 224 ? 2 : c < 240 ? 3 : 4;
        for (int i = 1; i < n && i < end - p; ++i) {
            unsigned char b = (unsigned char)p[i];
            if ((b & 192) != 128) return -1;
            if (i == 1 && ((c == 224 && b < 160) || (c == 237 && b >= 160) ||
                           (c == 240 && b < 144) || (c == 244 && b >= 144))) return -1;
        }
    } else if (enc->index == 2 && c > 127) return -1;
    else if (enc->index == 3 || enc->index == 4) {
        n = 2;
        if (end - p >= 2) {
            unsigned char high = (unsigned char)p[enc->index == 4];
            if (high >= 216 && high < 220) n = 4;
            if (high >= 220 && high < 224) return -1;
        }
    } else if (enc->index == 5 || enc->index == 6) n = 4;
    else if (enc->index > 6) {
        VALUE str = rb_enc_str_new(p, end - p, enc);
        VALUE first = rb_funcall(str, rb_intern("[]"), 1, INT2FIX(0));
        if (!RTEST(rb_funcall(first, rb_intern("valid_encoding?"), 0))) return -1;
        n = (int)RSTRING_LEN(first);
    }
    return end - p < n ? (int)(end - p) - n - 1 : n;
}
static inline unsigned int rb_enc_codepoint_len(const char *p, const char *end, int *len, rb_encoding *enc) {
    int n = rb_enc_precise_mbclen(p, end, enc);
    if (n <= 0) rb_raise(rb_eArgError, "invalid byte sequence in %s", enc->name);
    VALUE result = tungsten_ruby_request("encoding_scalar", rb_enc_str_new(p, n, enc), NULL, 0, NULL, 0);
    if (len) *len = n;
    return NUM2UINT(rb_ary_entry(result, 0));
}
static inline unsigned int rb_enc_mbc_to_codepoint(const char *p, const char *end, rb_encoding *enc) {
    if (p >= end) return 0;
    if (rb_enc_precise_mbclen(p, end, enc) <= 0) return (unsigned char)*p;
    return rb_enc_codepoint_len(p, end, NULL, enc);
}
static inline long rb_enc_strlen(const char *p, const char *end, rb_encoding *enc) {
    if (enc->index == 5 || enc->index == 6) return (end - p + 3) / 4;
    VALUE str = rb_enc_str_new(p, end - p, enc);
    return NUM2LONG(rb_funcall(str, rb_intern("length"), 0));
}
static inline char *rb_enc_nth(const char *p, const char *end, long index, rb_encoding *enc) {
    while (p < end && index-- > 0) {
        int n = rb_enc_precise_mbclen(p, end, enc);
        p += n > 0 ? n : 1;
    }
    return (char *)p;
}
static inline char *rb_enc_left_char_head(const char *start, const char *pos, const char *end, rb_encoding *enc) {
    if (pos >= end || pos <= start) return (char *)pos;
    while (start < pos) {
        const char *next = rb_enc_nth(start, end, 1, enc);
        if (next > pos) break;
        start = next;
    }
    return (char *)start;
}
static inline int tungsten_case_fold(rb_encoding *enc, char **p, const OnigUChar *end, OnigUChar *out) {
    int n = rb_enc_precise_mbclen(*p, (const char *)end, enc);
    if (n <= 0) return 0;
    VALUE str = rb_enc_str_new(*p, n, enc);
    VALUE folded = rb_funcall(str, rb_intern("downcase"), 1, ID2SYM(rb_intern("fold")));
    *p += n;
    int size = (int)RSTRING_LEN(folded);
    memcpy(out, RSTRING_PTR(folded), size);
    return size;
}
#define ONIGENC_MBC_CASE_FOLD(enc, flags, p, end, out) tungsten_case_fold(enc, p, end, out)
#ifdef __cplusplus
extern "C"
#endif
NORETURN(void rb_enc_raise(rb_encoding *enc, VALUE klass, const char *format, ...));
