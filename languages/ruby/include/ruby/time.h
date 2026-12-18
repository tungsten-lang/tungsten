#pragma once
#include <time.h>
#include <sys/time.h>

static inline VALUE rb_time_new(time_t sec, long usec) {
    return tungsten_ruby_request("time_at", Qnil, NULL, 0, NULL, rb_ary_new3(2, TIMET2NUM(sec), LONG2NUM(usec)));
}
static inline VALUE rb_time_nano_new(time_t sec, long nsec) {
    VALUE args = rb_ary_new3(3, TIMET2NUM(sec), LONG2NUM(nsec), ID2SYM(rb_intern("nsec")));
    return tungsten_ruby_request("time_at", Qnil, NULL, 0, NULL, args);
}
static inline VALUE rb_time_num_new(VALUE ts, VALUE offset) {
    VALUE time = tungsten_ruby_request("time_at", Qnil, NULL, 0, NULL, rb_ary_new3(1, ts));
    return NIL_P(offset) ? time : rb_funcall(time, rb_intern("localtime"), 1, offset);
}
static inline VALUE rb_time_timespec_new(const struct timespec *ts, int offset) {
    VALUE time = rb_time_nano_new(ts->tv_sec, ts->tv_nsec);
    if (offset == INT_MAX) return time;
    if (offset == INT_MAX - 1) return rb_funcall(time, rb_intern("utc"), 0);
    return rb_funcall(time, rb_intern("localtime"), 1, INT2NUM(offset));
}
static inline void rb_timespec_now(struct timespec *ts) { clock_gettime(CLOCK_REALTIME, ts); }
static inline struct timespec rb_time_timespec(VALUE val) {
    VALUE time = rb_time_num_new(val, Qnil);
    struct timespec ts;
    ts.tv_sec = NUM2TIMET(rb_funcall(time, rb_intern("to_i"), 0));
    ts.tv_nsec = NUM2LONG(rb_funcall(time, rb_intern("nsec"), 0));
    return ts;
}
static inline struct timeval rb_time_timeval(VALUE val) {
    struct timespec ts = rb_time_timespec(val);
    struct timeval tv;
    tv.tv_sec = ts.tv_sec;
    tv.tv_usec = ts.tv_nsec / 1000;
    return tv;
}
static inline struct timeval rb_time_interval(VALUE val) {
    if (RTEST(rb_funcall(val, rb_intern("is_a?"), 1, rb_cTime))) rb_raise(rb_eTypeError, "time interval required");
    struct timeval tv = rb_time_timeval(val);
    if (tv.tv_sec < 0) rb_raise(rb_eArgError, "time interval must not be negative");
    return tv;
}
