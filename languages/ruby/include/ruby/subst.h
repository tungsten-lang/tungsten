#pragma once
#define RUBY_METHOD_FUNC(fn) (fn)
#define RBASIC_CLASS(v) tungsten_ruby_request("basic_class", (v), NULL, 0, NULL, 0)
#define CLASS_OF(v) RBASIC_CLASS(v)
#define LONG2NUM(x) rb_int2inum(x)
#define NUM2LONG(x) rb_num2long(x)
#define NUM2INT(x) ((int)tungsten_ruby_request("int32", (x), NULL, 0, NULL, 0))
#define NUM2UINT(x) ((unsigned int)tungsten_ruby_request("uint32", (x), NULL, 0, NULL, 0))
#define RSTRING_PTR(v) ((char *)tungsten_ruby_request("str_ptr", (v), NULL, 0, NULL, 0))
#define RSTRING_LEN(v) ((long)tungsten_ruby_request("str_len", (v), NULL, 0, NULL, 0))
#define RB_FLOAT_TYPE_P(v) ((int)tungsten_ruby_request("float?", (v), NULL, 0, NULL, 0))
#define ID2SYM(id) ((VALUE)(id))
#define SYM2ID(sym) ((ID)(sym))
#define rb_define_method(mod, name, fn, n) ((void)tungsten_ruby_request((uintptr_t)(fn) == (uintptr_t)rb_f_notimplement ? "notimplemented" : "method", (mod), (name), (n), NULL, (uintptr_t)(fn)))
#define rb_define_singleton_method(mod, name, fn, n) ((void)tungsten_ruby_request("singleton", (mod), (name), (n), NULL, (uintptr_t)(fn)))
#define rb_define_private_method(mod, name, fn, n) ((void)tungsten_ruby_request("private", (mod), (name), (n), NULL, (uintptr_t)(fn)))
#define rb_define_protected_method(mod, name, fn, n) ((void)tungsten_ruby_request("protected", (mod), (name), (n), NULL, (uintptr_t)(fn)))
#define rb_define_module_function(mod, name, fn, n) ((void)tungsten_ruby_request("module_function", (mod), (name), (n), NULL, (uintptr_t)(fn)))
#define rb_define_global_function(name, fn, n) rb_define_module_function(rb_mKernel, name, fn, n)
#define rb_str_new_literal(s) rb_str_new((s), sizeof(s) - 1)
#define rb_utf8_str_new_literal(s) rb_utf8_str_new((s), sizeof(s) - 1)

#define RB_GLOBAL(id, path) extern VALUE id;
#include "globals.def"
#undef RB_GLOBAL

/* APIs defined by calling Ruby methods keep conversions in the guest. */
static inline VALUE rb_const_get(VALUE mod, ID name) {
    return tungsten_ruby_request("const_get", mod, NULL, 0, NULL, name);
}
static inline VALUE rb_float_new(double n) {
    uint64_t bits;
    memcpy(&bits, &n, sizeof n);
    return tungsten_ruby_request("float", Qnil, NULL, 0, NULL, bits);
}
static inline double RFLOAT_VALUE(VALUE value) {
    uint64_t bits = tungsten_ruby_request("double", value, NULL, 0, NULL, 0);
    double n;
    memcpy(&n, &bits, sizeof n);
    return n;
}
static inline VALUE rb_Float(VALUE n) {
    return rb_funcall(rb_mKernel, rb_intern("Float"), 1, n);
}
static inline VALUE rb_Rational(VALUE a, VALUE b) {
    return rb_funcall(rb_mKernel, rb_intern("Rational"), 2, a, b);
}
static inline VALUE rb_Complex(VALUE a, VALUE b) {
    return rb_funcall(rb_mKernel, rb_intern("Complex"), 2, a, b);
}
#define rb_Rational1(x) rb_Rational((x), INT2FIX(1))
#define rb_Rational2 rb_Rational
#define rb_rational_new rb_Rational
#define rb_rational_new1 rb_Rational1
#define rb_rational_new2 rb_Rational
#define rb_rational_num(x) rb_funcall((x), rb_intern("numerator"), 0)
#define rb_rational_den(x) rb_funcall((x), rb_intern("denominator"), 0)
#define rb_Complex1(x) rb_Complex((x), INT2FIX(0))
#define rb_Complex2 rb_Complex
#define rb_complex_new rb_Complex
#define rb_complex_new1 rb_Complex1
#define rb_complex_new2 rb_Complex
static inline VALUE rb_file_open_str(VALUE path, const char *mode) {
    return rb_funcall(rb_cFile, rb_intern("open"), 2, path, rb_str_new_cstr(mode));
}
static inline VALUE rb_file_open(const char *path, const char *mode) {
    return rb_file_open_str(rb_str_new_cstr(path), mode);
}
#define FilePathValue(obj) ((obj) = rb_funcall(rb_cFile, rb_intern("path"), 1, (obj)))
static inline VALUE rb_marshal_dump(VALUE obj, VALUE port) {
    return rb_funcall(rb_path2class("Marshal"), rb_intern("dump"), 2, obj, port);
}
static inline VALUE rb_marshal_load(VALUE data) {
    return rb_funcall(rb_path2class("Marshal"), rb_intern("load"), 1, data);
}
static inline VALUE rb_define_finalizer(VALUE obj, VALUE callable) {
    return rb_funcall(rb_path2class("ObjectSpace"), rb_intern("define_finalizer"), 2, obj, callable);
}
static inline VALUE rb_undefine_finalizer(VALUE obj) {
    return rb_funcall(rb_path2class("ObjectSpace"), rb_intern("undefine_finalizer"), 1, obj);
}

static inline VALUE rb_string_value(VALUE *v) {
    return *v = tungsten_ruby_request("string_value", *v, NULL, 0, NULL, 0);
}
static inline char *rb_string_value_ptr(VALUE *v) { return RSTRING_PTR(rb_string_value(v)); }
static inline char *rb_string_value_cstr(VALUE *v) {
    *v = tungsten_ruby_request("string_cstr", *v, NULL, 0, NULL, 0);
    return RSTRING_PTR(*v);
}
#define StringValue(v) rb_string_value(&(v))
#define StringValuePtr(v) rb_string_value_ptr(&(v))
#define StringValueCStr(v) rb_string_value_cstr(&(v))

static inline void rb_define_const(VALUE mod, const char *name, VALUE value) {
    tungsten_ruby_request("const_set", mod, NULL, 0, &value, rb_intern(name));
}
