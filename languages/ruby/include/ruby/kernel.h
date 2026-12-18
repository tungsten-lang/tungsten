#pragma once
#include <errno.h>
static inline void rb_need_block(void) {
    if (!rb_block_given_p()) rb_raise(rb_eLocalJumpError, "no block given");
}
static inline VALUE rb_block_proc(void) {
    if (!rb_block_given_p()) rb_raise(rb_eArgError, "tried to create Proc object without a block");
    return tungsten_ruby_request("block", Qnil, NULL, 0, NULL, 0);
}
static inline VALUE rb_block_lambda(void) { return tungsten_ruby_request("block_lambda", Qnil, NULL, 0, NULL, 0); }
static inline VALUE rb_yield_splat(VALUE ary) { return rb_yield_values2(RARRAY_LENINT(ary), RARRAY_PTR(ary)); }
static inline VALUE rb_catch_obj(VALUE tag, rb_block_call_func_t fn, VALUE data) {
    return rb_block_call(rb_mKernel, rb_intern("catch"), 1, &tag, fn, data);
}
static inline VALUE rb_catch(const char *tag, rb_block_call_func_t fn, VALUE data) {
    return rb_catch_obj(ID2SYM(rb_intern(tag)), fn, data);
}
NORETURN(static inline void rb_throw_obj(VALUE tag, VALUE data)) {
    rb_funcall(rb_mKernel, rb_intern("throw"), 2, tag, data);
    __builtin_unreachable();
}
NORETURN(static inline void rb_throw(const char *tag, VALUE data)) { rb_throw_obj(ID2SYM(rb_intern(tag)), data); }
NORETURN(static inline void rb_sys_fail(const char *msg)) { rb_syserr_fail(errno, msg); }
NORETURN(static inline void rb_syserr_fail_str(int err, VALUE msg)) { rb_exc_raise(rb_syserr_new_str(err, msg)); }
static inline VALUE rb_check_funcall(VALUE obj, ID mid, int argc, const VALUE *args) {
    return rb_obj_respond_to(obj, mid, 1) ? rb_funcallv(obj, mid, argc, args) : Qundef;
}
static inline VALUE rb_funcallv_public(VALUE obj, ID mid, int argc, const VALUE *args) {
    return tungsten_ruby_request("public", obj, NULL, argc, args, mid);
}
static inline VALUE rb_f_sprintf(int argc, const VALUE *args) {
    return rb_funcallv(rb_mKernel, rb_intern("sprintf"), argc, args);
}
static inline VALUE rb_str_format(int argc, const VALUE *args, VALUE fmt) {
    return rb_funcall(fmt, rb_intern("%"), 1, rb_ary_new_from_values(argc, args));
}
static inline VALUE rb_make_backtrace(void) { return tungsten_ruby_request("backtrace", Qnil, NULL, 0, NULL, 0); }
static inline void rb_set_end_proc(void (*fn)(VALUE), VALUE data) {
    tungsten_ruby_request("end_proc", data, NULL, 0, NULL, (uintptr_t)fn);
}
static inline VALUE tungsten_eval_string(VALUE str) {
    return tungsten_ruby_request("eval", str, NULL, 0, NULL, 0);
}
static inline VALUE rb_eval_string(const char *src) { return tungsten_eval_string(rb_utf8_str_new_cstr(src)); }
typedef VALUE (*tungsten_rescue_fn)(VALUE, VALUE);
typedef VALUE (*tungsten_recursive_fn)(VALUE, VALUE, int);
typedef enum { RB_WARN_CATEGORY_NONE, RB_WARN_CATEGORY_DEPRECATED, RB_WARN_CATEGORY_EXPERIMENTAL,
               RB_WARN_CATEGORY_PERFORMANCE } rb_warning_category_t;
#ifdef __cplusplus
extern "C" {
#endif
VALUE rb_exec_recursive(tungsten_recursive_fn fn, VALUE obj, VALUE data);
VALUE rb_protect(VALUE (*fn)(VALUE), VALUE arg, int *state);
NORETURN(void rb_jump_tag(int state));
VALUE rb_rescue2(VALUE (*body)(VALUE), VALUE arg, tungsten_rescue_fn handler, VALUE data, ...);
#ifdef __cplusplus
}
#endif
static inline VALUE rb_eval_string_protect(const char *src, int *state) {
    return rb_protect(tungsten_eval_string, rb_utf8_str_new_cstr(src), state);
}
static inline VALUE rb_rescue(VALUE (*body)(VALUE), VALUE arg, tungsten_rescue_fn handler, VALUE data) {
    return rb_rescue2(body, arg, handler, data, rb_eStandardError, (VALUE)0);
}
static inline void rb_category_warn(rb_warning_category_t category, const char *fmt, ...) {
    const char *names[] = {"", "deprecated", "experimental", "performance"};
    va_list ap;
    va_start(ap, fmt);
    VALUE msg = rb_vsprintf(fmt, ap);
    va_end(ap);
    tungsten_ruby_request("warning", msg, names[category], category, NULL, 0);
}
#define rb_warn(...) rb_category_warn(RB_WARN_CATEGORY_NONE, __VA_ARGS__)
