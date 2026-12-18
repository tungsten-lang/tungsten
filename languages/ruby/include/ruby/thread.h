#pragma once
#include "ruby.h"

#ifdef __cplusplus
extern "C" {
#endif
typedef void rb_unblock_function_t(void *);
#define RUBY_UBF_IO ((rb_unblock_function_t *)(intptr_t)-1)

int ruby_native_thread_p(void);
int ruby_thread_has_gvl_p(void);
void *rb_thread_call_without_gvl(void *(*function)(void *), void *data,
                                 rb_unblock_function_t *unblock, void *arg);
static inline VALUE rb_thread_current(void) { return rb_funcall(rb_cThread, rb_intern("current"), 0); }
static inline int rb_thread_alone(void) { return RARRAY_LEN(rb_funcall(rb_cThread, rb_intern("list"), 0)) == 1; }
static inline VALUE rb_thread_wakeup(VALUE thread) { return rb_funcall(thread, rb_intern("wakeup"), 0); }
static inline VALUE rb_thread_local_aref(VALUE thread, ID key) {
    return rb_funcall(thread, rb_intern("[]"), 1, ID2SYM(key));
}
static inline VALUE rb_thread_local_aset(VALUE thread, ID key, VALUE value) {
    return rb_funcall(thread, rb_intern("[]="), 2, ID2SYM(key), value);
}
static inline void rb_thread_wait_for(struct timeval delay) {
    VALUE seconds = rb_float_new(delay.tv_sec + delay.tv_usec / 1e6);
    rb_funcall(rb_mKernel, rb_intern("sleep"), 1, seconds);
}
static inline VALUE rb_thread_create(VALUE (*fn)(void *), void *data) {
    return tungsten_ruby_request("thread_create", rb_cThread, NULL, 0, data, (uintptr_t)fn);
}
#ifdef __cplusplus
}
#endif
