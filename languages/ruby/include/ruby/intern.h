#pragma once
#ifdef __cplusplus
extern "C" {
#endif
VALUE tungsten_ruby_request(const char *, VALUE, const char *, intptr_t, const void *, uintptr_t);
VALUE rb_funcall(VALUE recv, ID mid, int argc, ...);
#ifdef __cplusplus
}
#endif

static inline VALUE rb_path2class(const char *name) {
    return tungsten_ruby_request("constant", Qnil, name, 0, NULL, 0);
}
static inline VALUE rb_define_class_under(VALUE mod, const char *name, VALUE parent) {
    return tungsten_ruby_request("class", mod, name, 0, NULL, parent);
}
static inline VALUE rb_define_module_under(VALUE mod, const char *name) {
    return tungsten_ruby_request("module", mod, name, 0, NULL, Qnil);
}
static inline VALUE rb_define_class(const char *name, VALUE parent) {
    return rb_define_class_under(Qnil, name, parent);
}
static inline VALUE rb_define_module(const char *name) {
    return rb_define_module_under(Qnil, name);
}
static inline VALUE rb_obj_class(VALUE recv) {
    return tungsten_ruby_request("class_of", recv, NULL, 0, NULL, 0);
}
static inline ID rb_intern(const char *name) {
    return tungsten_ruby_request("intern", Qnil, name, 0, NULL, 0);
}
static inline VALUE rb_funcallv(VALUE recv, ID mid, int argc, const VALUE *args) {
    return tungsten_ruby_request("call", recv, NULL, argc, args, mid);
}
static inline VALUE rb_yield_values2(int n, const VALUE *args) {
    return tungsten_ruby_request("yield", Qnil, NULL, n, args, 0);
}
static inline VALUE rb_yield(VALUE arg) { return rb_yield_values2(1, &arg); }
static inline VALUE rb_str_new(const char *data, long len) {
    return tungsten_ruby_request("string", Qnil, NULL, len, data, 0);
}
static inline VALUE rb_utf8_str_new(const char *data, long len) {
    return tungsten_ruby_request("string", Qnil, NULL, len, data, 1);
}
static inline VALUE rb_str_new_cstr(const char *data) { return rb_str_new(data, strlen(data)); }
static inline VALUE rb_utf8_str_new_cstr(const char *data) { return rb_utf8_str_new(data, strlen(data)); }
static inline VALUE rb_ary_new_from_values(long count, const VALUE *values) {
    return tungsten_ruby_request("array", Qnil, NULL, count, values, 0);
}
static inline VALUE rb_ary_new(void) { return rb_ary_new_from_values(0, NULL); }
static inline VALUE rb_int2inum(long value) {
    return tungsten_ruby_request("int", Qnil, NULL, 0, NULL, (uintptr_t)value);
}
static inline long rb_num2long(VALUE value) {
    return (long)tungsten_ruby_request("long", value, NULL, 0, NULL, 0);
}
