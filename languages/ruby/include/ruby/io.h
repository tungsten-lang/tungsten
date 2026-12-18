#pragma once
#include "ruby.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/select.h>
#include <time.h>

#define FMODE_READABLE 1
#define FMODE_WRITABLE 2
#define FMODE_BINMODE 4
#define FMODE_SYNC 8
#define FMODE_TEXTMODE 4096
#define ECONV_UNIVERSAL_NEWLINE_DECORATOR 0x100
#define SSIZET2NUM(n) LONG2NUM(n)

typedef struct { VALUE self; int fd, mode; } rb_io_t;
struct rb_io_encoding {
    rb_encoding *enc, *enc2;
    int ecflags;
    VALUE ecopts;
};

static inline int rb_io_descriptor(VALUE io) {
    return (int)tungsten_ruby_request("io_descriptor", io, NULL, 0, NULL, 0);
}
static inline int rb_io_mode(VALUE io) {
    return (int)tungsten_ruby_request("io_mode", io, NULL, 0, NULL, 0);
}
static inline rb_io_t *tungsten_open_file(VALUE io, rb_io_t *fp) {
    fp->self = io;
    fp->fd = rb_io_descriptor(io);
    fp->mode = rb_io_mode(io);
    return fp;
}
#define GetOpenFile(io, fp) ((fp) = tungsten_open_file((io), (rb_io_t *)__builtin_alloca(sizeof(rb_io_t))))
static inline void rb_io_check_closed(rb_io_t *fp) { (void)rb_io_descriptor(fp->self); }
static inline void rb_io_check_readable(rb_io_t *fp) {
    rb_io_check_closed(fp);
    if (!(fp->mode & FMODE_READABLE)) rb_raise(rb_eIOError, "not opened for reading");
}
static inline void rb_io_check_writable(rb_io_t *fp) {
    rb_io_check_closed(fp);
    if (!(fp->mode & FMODE_WRITABLE)) rb_raise(rb_eIOError, "not opened for writing");
}
static inline VALUE rb_io_taint_check(VALUE io) { rb_check_frozen(io); return io; }
static inline VALUE rb_io_check_io(VALUE obj) { return rb_funcall(rb_cIO, rb_intern("try_convert"), 1, obj); }
static inline VALUE rb_io_close(VALUE io) { return rb_funcall(io, rb_intern("close"), 0); }
static inline VALUE rb_io_closed_p(VALUE io) { return rb_funcall(io, rb_intern("closed?"), 0); }
static inline VALUE rb_io_binmode(VALUE io) { return rb_funcall(io, rb_intern("binmode"), 0); }
static inline VALUE rb_io_path(VALUE io) { return rb_funcall(io, rb_intern("path"), 0); }
static inline VALUE rb_io_addstr(VALUE io, VALUE obj) { return rb_funcall(io, rb_intern("<<"), 1, obj); }
static inline VALUE rb_io_write(VALUE io, VALUE obj) { return rb_funcall(io, rb_intern("write"), 1, obj); }
static inline VALUE rb_io_print(int n, const VALUE *args, VALUE io) { return rb_funcallv(io, rb_intern("print"), n, args); }
static inline VALUE rb_io_printf(int n, const VALUE *args, VALUE io) { return rb_funcallv(io, rb_intern("printf"), n, args); }
static inline VALUE rb_io_puts(int n, const VALUE *args, VALUE io) { return rb_funcallv(io, rb_intern("puts"), n, args); }
static inline VALUE rb_io_open_descriptor(VALUE klass, int fd, int flags, VALUE path, VALUE timeout,
                                          const struct rb_io_encoding *enc) {
    VALUE args[] = {path, timeout, enc ? rb_enc_from_encoding(enc->enc) : Qnil,
                                  enc ? rb_enc_from_encoding(enc->enc2) : Qnil};
    return tungsten_ruby_request("io_open", klass, NULL, fd, args, flags);
}
static inline void rb_io_set_nonblock(rb_io_t *fp) {
    int flags = fcntl(fp->fd, F_GETFL);
    if (flags == -1 || fcntl(fp->fd, F_SETFL, flags | O_NONBLOCK) == -1) rb_sys_fail("fcntl");
    rb_funcall(fp->self, rb_intern("nonblock="), 1, Qtrue);
}
static inline void rb_fd_fix_cloexec(int fd) {
    if (fcntl(fd, F_SETFD, fd <= 2 ? 0 : FD_CLOEXEC) == -1) rb_sys_fail("fcntl");
}
static inline int rb_cloexec_open(const char *path, int flags, mode_t mode) {
    VALUE file = rb_str_new_cstr(path);
    return NUM2INT(rb_funcall(rb_cIO, rb_intern("sysopen"), 3, file, INT2NUM(flags), UINT2NUM(mode)));
}
static inline VALUE rb_io_wait(VALUE io, VALUE events, VALUE timeout) {
    return tungsten_ruby_request("io_wait", io, NULL, events, NULL, timeout);
}
static inline VALUE rb_io_maybe_wait(int error, VALUE io, VALUE events, VALUE timeout) {
    (void)rb_io_descriptor(io);
    if (error == EINTR) return events;
    if (error == EAGAIN || error == EWOULDBLOCK) return rb_io_wait(io, events, timeout);
    return Qnil;
}
static inline int rb_io_maybe_wait_readable(int error, VALUE io, VALUE timeout) {
    VALUE result = rb_io_maybe_wait(error, io, INT2FIX(1), timeout);
    return RTEST(result) ? NUM2INT(result) : 0;
}
static inline int rb_io_maybe_wait_writable(int error, VALUE io, VALUE timeout) {
    VALUE result = rb_io_maybe_wait(error, io, INT2FIX(4), timeout);
    return RTEST(result) ? NUM2INT(result) : 0;
}

typedef fd_set rb_fdset_t;
#define rb_fd_init(set) FD_ZERO(set)
#define rb_fd_set(fd, set) FD_SET((fd), (set))
#define rb_fd_term(set) ((void)(set))

static inline double tungsten_io_time(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}
/* select mutates its inputs. Keep the original sets across polls until
 * readiness or timeout and let other Ruby tasks make progress in between. */
static inline int rb_thread_fd_select(int n, rb_fdset_t *r, rb_fdset_t *w, rb_fdset_t *x, struct timeval *timeout) {
    double deadline = timeout ? tungsten_io_time() + timeout->tv_sec + timeout->tv_usec / 1e6 : 0;
    if (n < 0 || n > FD_SETSIZE) { errno = EINVAL; return -1; }
    for (;;) {
        fd_set rr, ww, xx;
        if (r) rr = *r;
        if (w) ww = *w;
        if (x) xx = *x;
        struct timeval zero = {0, 0};
        int rc = select(n, r ? &rr : NULL, w ? &ww : NULL, x ? &xx : NULL, &zero);
        if (rc < 0 && errno != EINTR) return -1;
        if (rc > 0 || (rc == 0 && timeout && tungsten_io_time() >= deadline)) {
            if (r) *r = rr;
            if (w) *w = ww;
            if (x) *x = xx;
            return rc;
        }
        tungsten_ruby_request("native_wait", Qnil, NULL, 0, NULL, 0);
    }
}
static inline int tungsten_wait_fd(int fd, int write) {
    if (fd < 0 || fd >= FD_SETSIZE) { errno = EINVAL; return -1; }
    fd_set set;
    FD_ZERO(&set);
    FD_SET(fd, &set);
    return rb_thread_fd_select(fd + 1, write ? NULL : &set, write ? &set : NULL, NULL, NULL);
}
static inline int rb_thread_wait_fd(int fd) { return tungsten_wait_fd(fd, 0); }
static inline int rb_thread_fd_writable(int fd) { return tungsten_wait_fd(fd, 1); }
