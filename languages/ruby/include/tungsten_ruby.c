/* Linked once per extension. The callback takes an ordinary Tungsten
 * closure and an unused nil argument. The stack-local request lives only
 * until the callback returns. No C frames survive a guest exception. */
#include "ruby.h"
#include <setjmp.h>
#include <errno.h>
#include <stdarg.h>
#include <stdlib.h>

typedef uintptr_t (*callback_t)(uintptr_t, uintptr_t);
typedef struct {
    callback_t callback;
    uintptr_t closure;
    uintptr_t *slot;
    const struct rb_native_block *iterator;
    struct recursive_call *recursive;
    jmp_buf unwind;
} invocation;

typedef struct {
    const char *op;
    VALUE receiver;
    const char *name;
    intptr_t count;
    const void *args;
    uintptr_t extra;
    VALUE result;
    uintptr_t failed;
} request;

#define RB_GLOBAL(id, path) VALUE id;
#include "ruby/globals.def"
#undef RB_GLOBAL

static void initialize_globals(void) {
#define RB_GLOBAL(id, path) id = rb_path2class(path);
#include "ruby/globals.def"
#undef RB_GLOBAL
}

#ifdef __cplusplus
extern "C" {
static thread_local invocation *current;
#else
static _Thread_local invocation *current;
#endif

VALUE tungsten_ruby_request(const char *op, VALUE recv, const char *name,
                            intptr_t n, const void *args, uintptr_t extra) {
    invocation *ctx = current;
    request req = { op, recv, name, n, args, extra, Qnil, 0 };
    if (ctx->iterator && strcmp(op, "call") == 0) {
        struct rb_native_block block = *ctx->iterator;
        ctx->iterator = NULL;
        return rb_block_call(recv, extra, (int)n, (const VALUE *)args, block.function, block.data);
    }
    ctx->slot[0] = (uintptr_t)&req;
    int saved_errno = errno;
    ctx->callback(ctx->closure, 0);
    errno = saved_errno;
    current = ctx;
    if (req.failed) longjmp(ctx->unwind, 1);
    return req.result;
}

VALUE rb_funcall(VALUE recv, ID mid, int argc, ...) {
    va_list ap;
    VALUE argv[argc > 0 ? argc : 1];
    va_start(ap, argc);
    for (int i = 0; i < argc; i++) argv[i] = va_arg(ap, VALUE);
    va_end(ap);
    return rb_funcallv(recv, mid, argc, argv);
}

/* Handle arbitrary callback data entirely in C. Re-raise after releasing
 * resources, including on a nonlocal exit from a guest callback. */
VALUE rb_ensure(VALUE (*body)(VALUE), VALUE arg, VALUE (*cleanup)(VALUE), VALUE data) {
    invocation *parent = current;
    invocation ctx;
    ctx.callback = parent->callback;
    ctx.closure = parent->closure;
    ctx.slot = parent->slot;
    ctx.iterator = NULL;
    ctx.recursive = NULL;
    current = &ctx;
    if (setjmp(ctx.unwind) != 0) {
        current = parent;
        cleanup(data);
        longjmp(parent->unwind, 1);
    }
    VALUE result = body(arg);
    current = parent;
    cleanup(data);
    return result;
}

VALUE rb_iterate(VALUE (*iterator)(VALUE), VALUE recv, rb_block_call_func_t function, VALUE data) {
    const struct rb_native_block block = { 0, function, data };
    const struct rb_native_block *old = current->iterator;
    current->iterator = &block;
    VALUE result = iterator(recv);
    current->iterator = old;
    return result;
}

static VALUE call_method(uintptr_t fn, int arity, VALUE *stack) {
    VALUE self = stack[0], *args = stack + 2;
    switch (arity) {
    case -9:
        return ((VALUE (*)(void *))fn)((void *)(stack[1] ? args[0] : self));
    case -8:
        ((void (*)(VALUE))fn)(self);
        return Qnil;
    case -7:
        ((rb_gvar_setter_t *)fn)(args[0], self, (VALUE *)args[1]);
        return Qnil;
    case -6:
        return ((rb_gvar_getter_t *)fn)(self, (VALUE *)args[0]);
    case -5:
        ((void (*)(VALUE, void *))fn)(args[0], (void *)self);
        return Qnil;
    case -4:
        return ((rb_block_call_func_t)fn)(stack[1] ? args[0] : Qnil, self, (int)stack[1], args, args[stack[1]]);
    case -3: ((void (*)(void))fn)(); return Qnil;
    case -2: return ((VALUE (*)(VALUE, VALUE))fn)(self, args[0]);
    case -1: return ((VALUE (*)(int, VALUE *, VALUE))fn)((int)stack[1], args, self);
    case 0: return ((VALUE (*)(VALUE))fn)(self);
    case 1: return ((VALUE (*)(VALUE, VALUE))fn)(self, args[0]);
    case 2: return ((VALUE (*)(VALUE, VALUE, VALUE))fn)(self, args[0], args[1]);
    case 3: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2]);
    case 4: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3]);
    case 5: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4]);
    case 6: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5]);
    case 7: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6]);
    case 8: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7]);
    case 9: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8]);
    case 10: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9]);
    case 11: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10]);
    case 12: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11]);
    case 13: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12]);
    case 14: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13]);
    case 15: return ((VALUE (*)(VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE, VALUE))fn)(self, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13], args[14]);
    default: return Qundef;
    }
}

__attribute__((visibility("default")))
uintptr_t tungsten_ruby_call_v1(callback_t callback, uintptr_t closure,
                                 uintptr_t *slot, uintptr_t target,
                                 intptr_t arity, VALUE *stack) {
    invocation *previous = current;
    invocation ctx;
    ctx.callback = callback;
    ctx.closure = closure;
    ctx.slot = slot;
    ctx.iterator = NULL;
    ctx.recursive = NULL;
    current = &ctx;
    if (setjmp(ctx.unwind) == 0) {
        if (arity == -3) initialize_globals();
        slot[1] = call_method(target, (int)arity, stack);
    }
    current = previous;
    return 0;
}
#ifdef __cplusplus
}
#endif

VALUE rb_int_positive_pow(long x, unsigned long y) {
    return rb_funcall(LONG2NUM(x), rb_intern("**"), 1, ULONG2NUM(y));
}

#include <stdio.h>
/* PRIsVALUE is a guest-aware conversion. Keep argument extraction in C
 * and let the guest formatter handle character widths and precision. */
static VALUE format_values(const char *fmt, va_list ap) {
    VALUE args = rb_ary_new();
    VALUE pattern = rb_str_buf_new((long)strlen(fmt));
    rb_ary_push(args, pattern);
    while (*fmt) {
        const char *p = strchr(fmt, '%');
        if (!p) { rb_str_cat_cstr(pattern, fmt); break; }
        rb_str_cat(pattern, fmt, p - fmt + 1);
        fmt = p + 1;
        if (*fmt == '%') { rb_str_cat(pattern, fmt++, 1); continue; }
        size_t prefix = strspn(fmt, "# +0-123456789.*");
        const char *specifier = fmt + prefix;
        size_t length = strspn(specifier, "lhztj");
        char type = specifier[length];
        int inspect = 0;
        while (fmt < specifier) {
            if (*fmt == '*') rb_ary_push(args, INT2NUM(va_arg(ap, int)));
            if (*fmt == '+' && type == 'V') inspect = 1;
            else rb_str_cat(pattern, fmt, 1);
            ++fmt;
        }
        VALUE value;
        if (type == 'V') {
            VALUE obj = va_arg(ap, VALUE);
            value = rb_funcall(obj, rb_intern(inspect ? "inspect" : "to_s"), 0);
            type = 's';
        } else if (type == 's') {
            const char *s = va_arg(ap, const char *);
            value = rb_str_new_cstr(s ? s : "(null)");
        } else if (type && strchr("diucxXo", type)) {
            int wide = length && *specifier != 'h';
            if (type == 'd' || type == 'i' || type == 'c')
                value = LONG2NUM(wide ? va_arg(ap, long) : va_arg(ap, int));
            else
                value = ULONG2NUM(wide ? va_arg(ap, unsigned long) : va_arg(ap, unsigned int));
        } else if (type && strchr("eEfFgGaA", type)) {
            value = DBL2NUM(va_arg(ap, double));
        } else {
            rb_raise(rb_eArgError, "invalid format");
        }
        rb_str_cat(pattern, &type, 1);
        rb_ary_push(args, value);
        fmt = specifier + length + 1;
    }
    return rb_funcallv(rb_mKernel, rb_intern("sprintf"), RARRAY_LENINT(args), RARRAY_PTR(args));
}

VALUE rb_vsprintf(const char *format, va_list ap) {
    for (const char *p = format; (p = strchr(p, '%')); ) {
        ++p;
        if (*p == '%') { ++p; continue; }
        if (p[strspn(p, "# +0-123456789.*")] == 'V') return format_values(format, ap);
    }
    va_list copy;
    va_copy(copy, ap);
    int size = vsnprintf(NULL, 0, format, copy);
    va_end(copy);
    if (size < 0) rb_raise(rb_eArgError, "invalid format");
    char *buf = malloc((size_t)size + 1);
    if (!buf) rb_exc_raise(rb_exc_new2(rb_eNoMemError, "out of memory"));
    vsnprintf(buf, (size_t)size + 1, format, ap);
    VALUE message = rb_str_new(buf, size);
    free(buf);
    return message;
}

void rb_enc_raise(rb_encoding *enc, VALUE klass, const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    VALUE message = rb_vsprintf(format, ap);
    va_end(ap);
    rb_exc_raise(rb_exc_new3(klass, rb_enc_associate(message, enc)));
}

void rb_raise(VALUE klass, const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    VALUE message = rb_vsprintf(format, ap);
    va_end(ap);
    rb_exc_raise(rb_exc_new3(klass, message));
}

VALUE rb_sprintf(const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    VALUE result = rb_vsprintf(format, ap);
    va_end(ap);
    return result;
}

VALUE rb_str_catf(VALUE str, const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    VALUE result = rb_str_vcatf(str, format, ap);
    va_end(ap);
    return result;
}

VALUE rb_protect(VALUE (*fn)(VALUE), VALUE arg, int *state) {
    invocation *parent = current;
    invocation ctx = {0};
    ctx.callback = parent->callback;
    ctx.closure = parent->closure;
    ctx.slot = parent->slot;
    current = &ctx;
    if (setjmp(ctx.unwind)) {
        current = parent;
        tungsten_ruby_request("handled", Qnil, NULL, 0, NULL, 0);
        if (state) *state = 1;
        return Qnil;
    }
    VALUE result = fn(arg);
    current = parent;
    if (state) *state = 0;
    return result;
}

void rb_jump_tag(int state) {
    tungsten_ruby_request("jump", Qnil, NULL, state, NULL, 0);
    __builtin_unreachable();
}

VALUE rb_rescue2(VALUE (*body)(VALUE), VALUE arg, tungsten_rescue_fn handler, VALUE data, ...) {
    int status;
    VALUE prior = rb_errinfo();
    VALUE result = rb_protect(body, arg, &status);
    if (!status) return result;
    VALUE error = rb_errinfo();
    va_list ap;
    va_start(ap, data);
    VALUE klass;
    while ((klass = va_arg(ap, VALUE)) && !RTEST(rb_obj_is_kind_of(error, klass))) {}
    va_end(ap);
    if (!klass) rb_jump_tag(status);
    result = handler ? handler(data, error) : Qnil;
    rb_set_errinfo(prior);
    return result;
}

struct recursive_call {
    tungsten_recursive_fn fn;
    VALUE obj;
    struct recursive_call *prior;
};
VALUE rb_exec_recursive(tungsten_recursive_fn fn, VALUE obj, VALUE data) {
    for (struct recursive_call *p = current->recursive; p; p = p->prior)
        if (p->fn == fn && p->obj == obj) return fn(obj, data, 1);
    struct recursive_call frame = {fn, obj, current->recursive};
    current->recursive = &frame;
    VALUE result = fn(obj, data, 0);
    current->recursive = frame.prior;
    return result;
}

#include "ruby/thread.h"
#include <pthread.h>
#include <signal.h>

int ruby_native_thread_p(void) { return current != NULL; }
int ruby_thread_has_gvl_p(void) { return current != NULL; }

/* Only this worker may run without the VM. Guest calls and the unblock
 * callback stay on the scheduler thread. The original C stack (including
 * pointers in data and arg) must remain live until the worker is joined. */
typedef struct {
    void *(*function)(void *);
    void *data;
    rb_unblock_function_t *unblock;
    void *arg;
    pthread_t worker;
    int done;
    int error;
    void *result;
} native_work;

static void *run_native_work(void *ptr) {
    native_work *work = (native_work *)ptr;
    if (work->unblock == RUBY_UBF_IO) {
        sigset_t set;
        sigemptyset(&set);
        sigaddset(&set, SIGURG);
        pthread_sigmask(SIG_UNBLOCK, &set, NULL);
    }
    errno = work->error;
    work->result = work->function(work->data);
    work->error = errno;
    __atomic_store_n(&work->done, 1, __ATOMIC_RELEASE);
    return NULL;
}

static VALUE wait_native_work(VALUE ptr) {
    native_work *work = (native_work *)ptr;
    while (!__atomic_load_n(&work->done, __ATOMIC_ACQUIRE)) {
        if (tungsten_ruby_request("native_wait", Qnil, NULL, 0, NULL, 0) && work->unblock) break;
    }
    return Qnil;
}

static void interrupt_io(int sig) { (void)sig; }

static VALUE finish_native_work(VALUE ptr) {
    native_work *work = (native_work *)ptr;
    if (!__atomic_load_n(&work->done, __ATOMIC_ACQUIRE) && work->unblock) {
        if (work->unblock == RUBY_UBF_IO) {
            /* A handler without SA_RESTART interrupts a blocking syscall.
             * Retry if the worker had yet to enter the call on first wake. */
            struct sigaction action, previous;
            memset(&action, 0, sizeof(action));
            action.sa_handler = interrupt_io;
            sigemptyset(&action.sa_mask);
            if (sigaction(SIGURG, &action, &previous) == 0) {
                const struct timespec delay = {0, 1000000};
                while (!__atomic_load_n(&work->done, __ATOMIC_ACQUIRE)) {
                    pthread_kill(work->worker, SIGURG);
                    nanosleep(&delay, NULL);
                }
                sigaction(SIGURG, &previous, NULL);
            }
        } else {
            work->unblock(work->arg);
        }
    }
    pthread_join(work->worker, NULL);
    return Qnil;
}

void *rb_thread_call_without_gvl(void *(*function)(void *), void *data,
                                 rb_unblock_function_t *unblock, void *arg) {
    native_work work;
    work.function = function;
    work.data = data;
    work.unblock = unblock;
    work.arg = arg;
    work.done = 0;
    work.error = errno;
    int error = pthread_create(&work.worker, NULL, run_native_work, &work);
    if (error) rb_syserr_fail(error, "pthread_create");
    rb_ensure(wait_native_work, (VALUE)&work, finish_native_work, (VALUE)&work);
    errno = work.error;
    return work.result;
}
