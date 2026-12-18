/* Exercise the public extension interfaces without a CRuby source tree. */
#include "ruby.h"
#include "ruby/io.h"
#include "ruby/thread.h"
#include <unistd.h>

static VALUE invoke_proc(void *data) {
    return rb_funcall((VALUE)data, rb_intern("call"), 0);
}

static VALUE spawn(VALUE self, VALUE proc) {
    return rb_thread_create(invoke_proc, (void *)proc);
}

static VALUE record_cleanup(VALUE log) {
    return rb_ary_push(log, ID2SYM(rb_intern("ensure")));
}

static VALUE yield_with_cleanup(VALUE self, VALUE log) {
    return rb_ensure(rb_yield, log, record_cleanup, log);
}

static void *read_byte(void *data) {
    int fd = *(int *)data;
    unsigned char byte;
    if (ruby_thread_has_gvl_p() || read(fd, &byte, 1) != 1) return (void *)Qnil;
    return (void *)INT2FIX(byte);
}

static VALUE receive(VALUE self, VALUE io) {
    int fd = rb_io_descriptor(io);
    rb_io_wait(io, INT2FIX(1), Qnil);
    return (VALUE)rb_thread_call_without_gvl(read_byte, &fd, RUBY_UBF_IO, NULL);
}

void Init_native_probe(void) {
    VALUE mod = rb_define_module("NativeProbe");
    rb_define_singleton_method(mod, "spawn", spawn, 1);
    rb_define_singleton_method(mod, "yield_with_cleanup", yield_with_cleanup, 1);
    rb_define_singleton_method(mod, "receive", receive, 1);
}
