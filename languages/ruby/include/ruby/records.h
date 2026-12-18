#pragma once
static inline VALUE rb_struct_aref(VALUE s, VALUE key) {
    return rb_funcall(s, rb_intern("[]"), 1, key);
}
static inline VALUE rb_struct_getmember(VALUE s, ID key) { return rb_struct_aref(s, ID2SYM(key)); }
static inline VALUE rb_struct_aset(VALUE s, VALUE key, VALUE value) {
    return rb_funcall(s, rb_intern("[]="), 2, key, value);
}
static inline VALUE rb_struct_members(VALUE s) { return rb_funcall(s, rb_intern("members"), 0); }
static inline VALUE rb_struct_s_members(VALUE klass) { return rb_struct_members(klass); }
static inline VALUE rb_struct_size(VALUE s) { return rb_funcall(s, rb_intern("size"), 0); }
static inline VALUE rb_struct_initialize(VALUE s, VALUE values) {
    return tungsten_ruby_request("init_slots", s, NULL, 0, NULL, values);
}
static inline VALUE rb_struct_new(VALUE klass, ...) {
    long count = RARRAY_LEN(rb_struct_s_members(klass));
    VALUE args = rb_ary_new_capa(count);
    va_list ap;
    va_start(ap, klass);
    for (long i = 0; i < count; ++i) rb_ary_push(args, va_arg(ap, VALUE));
    va_end(ap);
    return rb_funcallv(klass, rb_intern("new"), count, RARRAY_PTR(args));
}
static inline VALUE tungsten_record_fields(va_list ap, const char *name) {
    VALUE fields = rb_ary_new();
    if (name) rb_ary_push(fields, rb_str_new_cstr(name));
    const char *field;
    while ((field = va_arg(ap, const char *))) rb_ary_push(fields, ID2SYM(rb_intern(field)));
    return fields;
}
static inline VALUE rb_struct_define(const char *name, ...) {
    va_list ap;
    va_start(ap, name);
    VALUE fields = tungsten_record_fields(ap, name);
    va_end(ap);
    return rb_funcallv(rb_cStruct, rb_intern("new"), RARRAY_LENINT(fields), RARRAY_PTR(fields));
}
static inline VALUE rb_struct_define_under(VALUE outer, const char *name, ...) {
    va_list ap;
    va_start(ap, name);
    VALUE fields = tungsten_record_fields(ap, NULL);
    va_end(ap);
    VALUE klass = rb_funcallv(rb_cStruct, rb_intern("new"), RARRAY_LENINT(fields), RARRAY_PTR(fields));
    return rb_funcall(outer, rb_intern("const_set"), 2, ID2SYM(rb_intern(name)), klass);
}
static inline VALUE rb_data_define(VALUE superclass, ...) {
    va_list ap;
    va_start(ap, superclass);
    VALUE fields = tungsten_record_fields(ap, NULL);
    va_end(ap);
    return tungsten_ruby_request("data_define", superclass ? superclass : Qnil, NULL,
                                 RARRAY_LEN(fields), RARRAY_PTR(fields), 0);
}

typedef struct {
    VALUE begin, end, step;
    int exclude_end;
} rb_arithmetic_sequence_components_t;
static inline VALUE rb_range_new(VALUE start, VALUE end, int exclude_end) {
    return rb_funcall(rb_cRange, rb_intern("new"), 3, start, end, RBOOL(exclude_end));
}
static inline int rb_range_values(VALUE val, VALUE *start, VALUE *end, int *exclude_end) {
    VALUE parts = tungsten_ruby_request("range_parts", val, NULL, 0, NULL, 0);
    if (NIL_P(parts)) return 0;
    *start = rb_ary_entry(parts, 0);
    *end = rb_ary_entry(parts, 1);
    *exclude_end = RTEST(rb_ary_entry(parts, 3));
    return 1;
}
static inline int rb_arithmetic_sequence_extract(VALUE val, rb_arithmetic_sequence_components_t *out) {
    VALUE parts = tungsten_ruby_request("range_parts", val, NULL, 0, NULL, 1);
    if (NIL_P(parts)) return 0;
    out->begin = rb_ary_entry(parts, 0);
    out->end = rb_ary_entry(parts, 1);
    out->step = rb_ary_entry(parts, 2);
    out->exclude_end = RTEST(rb_ary_entry(parts, 3));
    return 1;
}
static inline VALUE rb_arithmetic_sequence_beg_len_step(VALUE val, long *start, long *size,
                                                         long *step, long len, int err) {
    VALUE parts = tungsten_ruby_request(step ? "sequence_span" : "range_span", val, NULL, len, NULL, err);
    if (parts == Qfalse) return Qfalse;
    if (step) *step = NUM2LONG(rb_ary_entry(parts, 2));
    VALUE begin = rb_ary_entry(parts, 0);
    if (NIL_P(begin)) return Qnil;
    *start = NUM2LONG(begin);
    *size = NUM2LONG(rb_ary_entry(parts, 1));
    return Qtrue;
}
static inline VALUE rb_range_beg_len(VALUE val, long *start, long *size, long len, int err) {
    return rb_arithmetic_sequence_beg_len_step(val, start, size, NULL, len, err);
}
