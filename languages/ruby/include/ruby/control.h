#pragma once
static inline void rb_gc_register_address(VALUE *slot) {
    tungsten_ruby_request("gc_address", Qnil, NULL, 1, slot, 0);
}
static inline void rb_gc_unregister_address(VALUE *slot) {
    tungsten_ruby_request("gc_address", Qnil, NULL, 0, slot, 0);
}
#define rb_global_variable rb_gc_register_address
static inline void rb_gc_register_mark_object(VALUE obj) {
    tungsten_ruby_request("gc_mark", Qnil, NULL, 0, NULL, obj);
}
static inline void rb_gc_adjust_memory_usage(ssize_t delta) {
    tungsten_ruby_request("gc_adjust", Qnil, NULL, delta, NULL, 0);
}
static inline void rb_gc(void) { rb_funcall(rb_mGC, rb_intern("start"), 0); }
static inline VALUE rb_gc_enable(void) { return rb_funcall(rb_mGC, rb_intern("enable"), 0); }
static inline VALUE rb_gc_disable(void) { return rb_funcall(rb_mGC, rb_intern("disable"), 0); }
static inline VALUE rb_gc_latest_gc_info(VALUE arg) {
    return rb_funcall(rb_mGC, rb_intern("latest_gc_info"), 1, arg);
}

static inline VALUE rb_fiber_current(void) { return rb_funcall(rb_cFiber, rb_intern("current"), 0); }
static inline VALUE rb_fiber_alive_p(VALUE fiber) { return rb_funcall(fiber, rb_intern("alive?"), 0); }
static inline VALUE rb_fiber_resume(VALUE fiber, int argc, const VALUE *argv) {
    return rb_funcallv(fiber, rb_intern("resume"), argc, argv);
}
static inline VALUE rb_fiber_yield(int argc, const VALUE *argv) {
    return rb_funcallv(rb_cFiber, rb_intern("yield"), argc, argv);
}
static inline VALUE rb_fiber_raise(VALUE fiber, int argc, const VALUE *argv) {
    return rb_funcallv(fiber, rb_intern("raise"), argc, argv);
}
static inline VALUE rb_fiber_new(rb_block_call_func_t fn, VALUE data) {
    return rb_block_call(rb_cFiber, rb_intern("new"), 0, NULL, fn, data);
}

typedef uint32_t rb_event_flag_t;
#define RUBY_EVENT_LINE 1
#define RUBY_EVENT_CLASS 2
#define RUBY_EVENT_END 4
#define RUBY_EVENT_CALL 8
#define RUBY_EVENT_RETURN 16
#define RUBY_EVENT_C_CALL 32
#define RUBY_EVENT_C_RETURN 64
#define RUBY_EVENT_RAISE 128
#define RUBY_EVENT_ALL 255
#define RUBY_EVENT_B_CALL 256
#define RUBY_EVENT_B_RETURN 512
#define RUBY_EVENT_THREAD_BEGIN 1024
#define RUBY_EVENT_THREAD_END 2048
#define RUBY_EVENT_FIBER_SWITCH 4096
#define RUBY_EVENT_SCRIPT_COMPILED 8192
#define RUBY_EVENT_RESCUE 16384
static inline VALUE rb_tracepoint_new(VALUE thread, rb_event_flag_t mask,
                                      void (*fn)(VALUE, void *), void *data) {
    return tungsten_ruby_request("tracepoint", thread, NULL, mask, data, (uintptr_t)fn);
}
static inline VALUE rb_tracepoint_enabled_p(VALUE tp) { return rb_funcall(tp, rb_intern("enabled?"), 0); }
static inline VALUE rb_tracepoint_enable(VALUE tp) { return rb_funcall(tp, rb_intern("enable"), 0); }
static inline VALUE rb_tracepoint_disable(VALUE tp) { return rb_funcall(tp, rb_intern("disable"), 0); }

#define RB_PASS_KEYWORDS 1
#define RB_NO_KEYWORDS 0
#define RB_PASS_CALLED_KEYWORDS rb_keyword_given_p()
static inline int rb_keyword_given_p(void) { return (int)tungsten_ruby_request("keywords?", Qnil, NULL, 0, NULL, 0); }
static inline ID rb_frame_this_func(void) { return tungsten_ruby_request("frame_name", Qnil, NULL, 0, NULL, 0); }
static inline int rb_block_given_p(void) { return !NIL_P(tungsten_ruby_request("block", Qnil, NULL, 0, NULL, 0)); }
static inline VALUE rb_proc_new(rb_block_call_func_t fn, VALUE data) {
    return tungsten_ruby_request("proc_new", data, NULL, 0, NULL, (uintptr_t)fn);
}
static inline VALUE rb_obj_is_proc(VALUE obj) { return tungsten_ruby_request("proc?", obj, NULL, 0, NULL, 0); }
static inline int rb_proc_arity(VALUE proc) { return NUM2INT(rb_funcall(proc, rb_intern("arity"), 0)); }
static inline VALUE rb_proc_call_with_block_kw(VALUE proc, int argc, const VALUE *argv, VALUE block, int kw) {
    return tungsten_ruby_request(kw ? "proc_call_kw" : "proc_call", proc, NULL, argc, argv, block);
}
static inline VALUE rb_proc_call_with_block(VALUE proc, int argc, const VALUE *argv, VALUE block) {
    return rb_proc_call_with_block_kw(proc, argc, argv, block, RB_NO_KEYWORDS);
}
static inline VALUE rb_proc_call_kw(VALUE proc, VALUE args, int kw) {
    return rb_proc_call_with_block_kw(proc, RARRAY_LENINT(args), RARRAY_PTR(args), Qnil, kw);
}
static inline VALUE rb_proc_call(VALUE proc, VALUE args) { return rb_proc_call_kw(proc, args, RB_NO_KEYWORDS); }

#define NORETURN(decl) __attribute__((noreturn)) decl
#define UNREACHABLE_RETURN(x) __builtin_unreachable()
static inline VALUE rb_exc_new3(VALUE klass, VALUE msg) { return rb_funcall(klass, rb_intern("new"), 1, msg); }
static inline VALUE rb_exc_new(VALUE klass, const char *msg, long size) { return rb_exc_new3(klass, rb_str_new(msg, size)); }
static inline VALUE rb_exc_new2(VALUE klass, const char *msg) { return rb_exc_new(klass, msg, strlen(msg)); }
#define rb_exc_new_str rb_exc_new3
#define rb_exc_new_cstr rb_exc_new2
static inline VALUE rb_make_exception(int count, const VALUE *args) {
    return tungsten_ruby_request("make_exception", Qnil, NULL, count, args, 0);
}
static inline VALUE rb_errinfo(void) { return tungsten_ruby_request("errinfo", Qnil, NULL, 0, NULL, 0); }
static inline void rb_set_errinfo(VALUE exc) { tungsten_ruby_request("set_errinfo", exc, NULL, 0, NULL, 0); }
static inline VALUE rb_syserr_new_str(int code, VALUE msg) {
    return rb_funcall(rb_eSystemCallError, rb_intern("new"), 2, msg, INT2NUM(code));
}
static inline VALUE rb_syserr_new(int code, const char *msg) {
    return rb_syserr_new_str(code, msg ? rb_str_new_cstr(msg) : Qnil);
}
NORETURN(static inline void rb_exc_raise(VALUE exc)) {
    tungsten_ruby_request("exc_raise", exc, NULL, 0, NULL, 0);
    __builtin_unreachable();
}
NORETURN(static inline void rb_error_frozen_object(VALUE obj)) {
    tungsten_ruby_request("frozen_error", obj, NULL, 0, NULL, 0);
    __builtin_unreachable();
}
#ifdef __cplusplus
extern "C"
#endif
NORETURN(void rb_raise(VALUE klass, const char *format, ...));
