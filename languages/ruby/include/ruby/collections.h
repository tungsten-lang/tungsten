#pragma once
#include <stdarg.h>
#include <alloca.h>
#define ULONG2NUM(x) tungsten_ruby_request("uint", Qnil, NULL, 0, NULL, (uintptr_t)(x))
#define ULL2NUM(x) ULONG2NUM(x)
#define SIZET2NUM(x) ULONG2NUM(x)
#define RARRAY_LEN(a) ((long)tungsten_ruby_request("array_len", (a), NULL, 0, NULL, 0))
#define RARRAY_LENINT(a) ((int)RARRAY_LEN(a))
#define RARRAY_PTR(a) ((VALUE *)tungsten_ruby_request("array_ptr", (a), NULL, 0, NULL, 0))
#define RARRAY_AREF(a, i) rb_ary_entry((a), (i))
#define RARRAY_ASET(a, i, x) rb_ary_store((a), (i), (x))
#define RB_BLOCK_CALL_FUNC_ARGLIST(yielded, data) VALUE yielded, VALUE data, int argc, const VALUE *argv, VALUE blockarg
typedef VALUE (*rb_block_call_func_t)(RB_BLOCK_CALL_FUNC_ARGLIST(yielded, data));
struct rb_native_block { ID method; rb_block_call_func_t function; VALUE data; };

static inline VALUE rb_block_call(VALUE obj, ID method, int argc, const VALUE *argv, rb_block_call_func_t fn, VALUE data) {
    if (!fn) return tungsten_ruby_request("call_with_block", obj, NULL, argc, argv, method);
    struct rb_native_block block = { method, fn, data };
    return tungsten_ruby_request("call_block", obj, NULL, argc, argv, (uintptr_t)&block);
}
#ifdef __cplusplus
extern "C"
#endif
VALUE rb_iterate(VALUE (*iterator)(VALUE), VALUE recv, rb_block_call_func_t fn, VALUE data);

static inline VALUE rb_each(VALUE obj) { return rb_funcallv(obj, rb_intern("each"), 0, NULL); }
static inline void rb_mem_clear(VALUE *ptr, long count) {
    for (long i = 0; i < count; i++) ptr[i] = Qnil;
}
static inline void rb_bad_arguments(void) {
    tungsten_ruby_request("bad_arguments", Qnil, NULL, 0, NULL, 0);
}

#define RB_SCAN_ARGS_PASS_CALLED_KEYWORDS 0
#define RB_SCAN_ARGS_KEYWORDS 1
#define RB_SCAN_ARGS_LAST_HASH_KEYWORDS 3
#define rb_scan_args(...) rb_scan_args_kw(RB_SCAN_ARGS_PASS_CALLED_KEYWORDS, __VA_ARGS__)
static inline int rb_scan_args_kw(int mode, int argc, const VALUE *argv, const char *format, ...) {
    const char *f = format;
    int required = (*f >= '0' && *f <= '9') ? *f++ - '0' : 0;
    int optional = (*f >= '0' && *f <= '9') ? *f++ - '0' : 0;
    int splat = *f == '*';
    if (splat) f++;
    int trailing = (*f >= '0' && *f <= '9') ? *f++ - '0' : 0;
    VALUE keywords = Qnil;
    if (*f == ':' && argc > 0) {
        int take = mode == RB_SCAN_ARGS_KEYWORDS ||
                   (mode == RB_SCAN_ARGS_LAST_HASH_KEYWORDS && TYPE(argv[argc-1]) == T_HASH) ||
                   (mode == RB_SCAN_ARGS_PASS_CALLED_KEYWORDS && tungsten_ruby_request("keywords?", Qnil, NULL, 0, NULL, 0));
        if (take) {
            keywords = argv[--argc];
            if (TYPE(keywords) != T_HASH) rb_bad_arguments();
            keywords = rb_funcall(keywords, rb_intern("dup"), 0);
        }
    }
    if (argc < required + trailing || (!splat && argc > required + optional + trailing)) rb_bad_arguments();
    va_list ap;
    va_start(ap, format);
    int pos = 0;
    for (int i = 0; i < required + optional; i++) {
        VALUE *slot = va_arg(ap, VALUE *);
        VALUE val = pos < argc - trailing ? argv[pos++] : Qnil;
        if (slot) *slot = val;
    }
    if (splat) {
        VALUE *slot = va_arg(ap, VALUE *);
        if (slot) *slot = rb_ary_new_from_values(argc - trailing - pos, argv + pos);
    }
    for (int i = 0; i < trailing; i++) {
        VALUE *slot = va_arg(ap, VALUE *);
        if (slot) *slot = argv[argc - trailing + i];
    }
    if (*f == ':') {
        VALUE *slot = va_arg(ap, VALUE *);
        if (slot) *slot = keywords;
        f++;
    }
    if (*f == '&') {
        VALUE *slot = va_arg(ap, VALUE *);
        if (slot) *slot = tungsten_ruby_request("block", Qnil, NULL, 0, NULL, 0);
        f++;
    }
    va_end(ap);
    if (*f) rb_bad_arguments();
    return argc;
}

static inline VALUE rb_yield_values(int count, ...) {
    VALUE *argv = (VALUE *)alloca(sizeof(VALUE) * count);
    va_list ap;
    va_start(ap, count);
    for (int i = 0; i < count; i++) argv[i] = va_arg(ap, VALUE);
    va_end(ap);
    return rb_yield_values2(count, argv);
}

typedef VALUE rb_enumerator_size_func(VALUE, VALUE, VALUE);
static inline VALUE rb_enumeratorize_with_size(VALUE obj, VALUE meth, int n, const VALUE *args,
                                               rb_enumerator_size_func *size) {
    VALUE *argv = (VALUE *)alloca(sizeof(VALUE) * (n + 1));
    argv[0] = meth;
    if (n) memcpy(argv + 1, args, sizeof(VALUE) * n);
    return tungsten_ruby_request("enum", obj, NULL, n + 1, argv, (uintptr_t)size);
}
#define rb_enumeratorize(obj, meth, n, args) rb_enumeratorize_with_size(obj, meth, n, args, NULL)

static inline VALUE rb_ary_new_from_args(long count, ...) {
    VALUE *args = (VALUE *)alloca(sizeof(VALUE) * count);
    va_list ap;
    va_start(ap, count);
    for (long i = 0; i < count; i++) args[i] = va_arg(ap, VALUE);
    va_end(ap);
    return rb_ary_new_from_values(count, args);
}
static inline VALUE rb_ary_new_capa(long capacity) {
    if (capacity < 0 || (unsigned long)capacity > LONG_MAX / sizeof(VALUE)) rb_bad_arguments();
    return rb_ary_new();
}
#define rb_ary_new2 rb_ary_new_capa
#define rb_ary_new3 rb_ary_new_from_args
#define rb_assoc_new(a, b) rb_ary_new_from_args(2, (a), (b))
static inline VALUE rb_Array(VALUE obj) { return rb_funcall(rb_mKernel, rb_intern("Array"), 1, obj); }
static inline VALUE rb_ary_to_ary(VALUE obj) {
    return tungsten_ruby_request("ary_to_ary", obj, NULL, 0, NULL, 0);
}
static inline VALUE rb_ary_aref(int n, const VALUE *args, VALUE a) { return rb_funcallv(a, rb_intern("[]"), n, args); }
static inline VALUE rb_ary_cat(VALUE a, const VALUE *args, long n) { return rb_funcallv(a, rb_intern("push"), (int)n, args); }
static inline VALUE rb_ary_subseq(VALUE a, long begin, long n) {
    if (begin < 0 || n < 0) return Qnil;
    return rb_funcall(a, rb_intern("[]"), 2, LONG2NUM(begin), LONG2NUM(n));
}
static inline void rb_ary_store(VALUE a, long index, VALUE value) {
    rb_funcall(a, rb_intern("[]="), 2, LONG2NUM(index), value);
}
static inline VALUE rb_ary_clear(VALUE a) { return rb_funcall(a, rb_intern("clear"), 0); }
static inline VALUE rb_ary_dup(VALUE a) { return rb_funcall(a, rb_intern("dup"), 0); }
static inline VALUE rb_ary_to_s(VALUE a) { return rb_funcall(a, rb_intern("to_s"), 0); }
static inline VALUE rb_ary_pop(VALUE a) { return rb_funcall(a, rb_intern("pop"), 0); }
static inline VALUE rb_ary_shift(VALUE a) { return rb_funcall(a, rb_intern("shift"), 0); }
static inline VALUE rb_ary_reverse(VALUE a) { return rb_funcall(a, rb_intern("reverse!"), 0); }
static inline VALUE rb_ary_sort(VALUE a) { return rb_funcall(a, rb_intern("sort"), 0); }
static inline VALUE rb_ary_sort_bang(VALUE a) { return rb_funcall(a, rb_intern("sort!"), 0); }
static inline VALUE rb_ary_freeze(VALUE a) { return rb_funcall(a, rb_intern("freeze"), 0); }
static inline VALUE rb_ary_entry(VALUE a, long i) { return rb_funcall(a, rb_intern("[]"), 1, LONG2NUM(i)); }
static inline VALUE rb_ary_delete_at(VALUE a, long i) { return rb_funcall(a, rb_intern("delete_at"), 1, LONG2NUM(i)); }
static inline VALUE rb_ary_rotate(VALUE a, long i) { return rb_funcall(a, rb_intern("rotate!"), 1, LONG2NUM(i)); }
static inline VALUE rb_ary_includes(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("include?"), 1, v); }
static inline VALUE rb_ary_delete(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("delete"), 1, v); }
static inline VALUE rb_ary_join(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("join"), 1, v); }
static inline VALUE rb_ary_push(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("push"), 1, v); }
static inline VALUE rb_ary_concat(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("concat"), 1, v); }
static inline VALUE rb_ary_plus(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("+"), 1, v); }
static inline VALUE rb_ary_unshift(VALUE a, VALUE v) { return rb_funcall(a, rb_intern("unshift"), 1, v); }

static inline VALUE rb_Hash(VALUE value) { return rb_funcall(rb_mKernel, rb_intern("Hash"), 1, value); }
static inline VALUE rb_hash(VALUE value) { return tungsten_ruby_request("hash", value, NULL, 0, NULL, 0); }
static inline VALUE rb_hash_new(void) { return rb_funcall(rb_cHash, rb_intern("new"), 0); }
static inline VALUE rb_hash_new_capa(long capacity) {
    return tungsten_ruby_request("hash_capacity", Qnil, NULL, 0, NULL, capacity);
}
static inline VALUE rb_ident_hash_new(void) { return rb_funcall(rb_hash_new(), rb_intern("compare_by_identity"), 0); }
static inline VALUE rb_hash_delete_if(VALUE h) { return rb_block_call(h, rb_intern("delete_if"), 0, NULL, NULL, Qnil); }
static inline VALUE rb_hash_lookup2(VALUE h, VALUE k, VALUE fallback) {
    return tungsten_ruby_request("hash_lookup", h, NULL, 1, &k, fallback);
}
static inline VALUE rb_hash_lookup(VALUE h, VALUE k) { return rb_hash_lookup2(h, k, Qnil); }
static inline VALUE rb_hash_aset(VALUE h, VALUE k, VALUE v) { return rb_funcall(h, rb_intern("[]="), 2, k, v); }
static inline VALUE rb_hash_clear(VALUE h) { return rb_funcall(h, rb_intern("clear"), 0); }
static inline VALUE rb_hash_dup(VALUE h) { return rb_funcall(h, rb_intern("dup"), 0); }
static inline VALUE rb_hash_size(VALUE h) { return rb_funcall(h, rb_intern("size"), 0); }
static inline VALUE rb_hash_freeze(VALUE h) { return rb_funcall(h, rb_intern("freeze"), 0); }
static inline VALUE rb_hash_aref(VALUE h, VALUE v) { return rb_funcall(h, rb_intern("[]"), 1, v); }
static inline VALUE rb_hash_fetch(VALUE h, VALUE v) { return rb_funcall(h, rb_intern("fetch"), 1, v); }
static inline VALUE rb_hash_delete(VALUE h, VALUE v) { return rb_funcall(h, rb_intern("delete"), 1, v); }
static inline VALUE rb_hash_set_ifnone(VALUE h, VALUE v) { return rb_funcall(h, rb_intern("default="), 1, v); }
static inline void rb_hash_foreach(VALUE h, int (*fn)(VALUE, VALUE, VALUE), VALUE data) {
    VALUE keys = rb_funcall(h, rb_intern("keys"), 0);
    long n = RARRAY_LEN(keys);
    VALUE *elements = RARRAY_PTR(keys);
    for (long i = 0; i < n; i++) {
        VALUE k = elements[i], v = rb_hash_lookup2(h, k, Qundef);
        if (v == Qundef) continue;
        int action = fn(k, v, data);
        if (action == ST_STOP) break;
        if (action == ST_DELETE) rb_hash_delete(h, k);
    }
}
static inline void rb_hash_bulk_insert(long n, const VALUE *pairs, VALUE h) {
    if (n % 2) rb_bad_arguments();
    for (long i = 0; i < n; i += 2) rb_hash_aset(h, pairs[i], pairs[i+1]);
}

/* Incremental Jenkins one-at-a-time hash, independent of the table's
 * internal key representation. */
static inline st_index_t rb_hash_start(st_index_t seed) { return seed; }
static inline st_index_t rb_hash_uint32(st_index_t h, uint32_t word) {
    h += word;
    h += h << 10;
    return h ^ (h >> 6);
}
static inline st_index_t rb_hash_end(st_index_t h) {
    h += h << 3;
    h ^= h >> 11;
    return h + (h << 15);
}

static inline VALUE rb_set_new(void) { return rb_funcall(rb_path2class("Set"), rb_intern("new"), 0); }
static inline VALUE rb_set_new_capa(long capacity) {
    if (capacity < 0) rb_bad_arguments();
    return rb_set_new();
}
static inline int rb_set_add(VALUE set, VALUE obj) { return RTEST(rb_funcall(set, rb_intern("add?"), 1, obj)); }
static inline int rb_set_delete(VALUE set, VALUE obj) { return RTEST(rb_funcall(set, rb_intern("delete?"), 1, obj)); }
static inline int rb_set_lookup(VALUE set, VALUE obj) { return RTEST(rb_funcall(set, rb_intern("include?"), 1, obj)); }
static inline VALUE rb_set_clear(VALUE set) { return rb_funcall(set, rb_intern("clear"), 0); }
static inline size_t rb_set_size(VALUE set) { return NUM2LONG(rb_funcall(set, rb_intern("size"), 0)); }
static inline void rb_set_foreach(VALUE set, int (*fn)(VALUE, VALUE), VALUE data) {
    VALUE items = rb_funcall(set, rb_intern("to_a"), 0);
    long n = RARRAY_LEN(items);
    VALUE *elements = RARRAY_PTR(items);
    for (long i = 0; i < n; i++) {
        int action = fn(elements[i], data);
        if (action == ST_STOP) break;
        if (action == ST_DELETE) rb_set_delete(set, elements[i]);
    }
}

#ifdef __cplusplus
extern "C"
#endif
VALUE rb_ensure(VALUE (*body)(VALUE), VALUE arg, VALUE (*cleanup)(VALUE), VALUE data);
static inline VALUE rb_mutex_new(void) { return rb_funcall(rb_path2class("Mutex"), rb_intern("new"), 0); }
static inline VALUE rb_mutex_locked_p(VALUE mutex) { return rb_funcall(mutex, rb_intern("locked?"), 0); }
static inline VALUE rb_mutex_lock(VALUE mutex) { return rb_funcall(mutex, rb_intern("lock"), 0); }
static inline VALUE rb_mutex_trylock(VALUE mutex) { return rb_funcall(mutex, rb_intern("try_lock"), 0); }
static inline VALUE rb_mutex_unlock(VALUE mutex) { return rb_funcall(mutex, rb_intern("unlock"), 0); }
static inline VALUE rb_mutex_sleep(VALUE mutex, VALUE timeout) {
    return rb_funcall(mutex, rb_intern("sleep"), 1, timeout);
}
static inline VALUE rb_mutex_synchronize(VALUE mutex, VALUE (*fn)(VALUE), VALUE data) {
    rb_mutex_lock(mutex);
    return rb_ensure(fn, data, rb_mutex_unlock, mutex);
}
