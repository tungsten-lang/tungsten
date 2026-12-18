#pragma once
typedef VALUE (*rb_alloc_func_t)(VALUE);
static inline void rb_define_alloc_func(VALUE klass, rb_alloc_func_t fn) {
    tungsten_ruby_request("allocator_set", klass, NULL, 0, NULL, (uintptr_t)fn);
}
static inline void rb_undef_alloc_func(VALUE klass) { rb_define_alloc_func(klass, NULL); }
static inline VALUE tungsten_default_alloc(VALUE klass) {
    return tungsten_ruby_request("default_alloc", klass, NULL, 0, NULL, 0);
}
static inline rb_alloc_func_t rb_get_alloc_func(VALUE klass) {
    return (rb_alloc_func_t)tungsten_ruby_request("allocator_get", klass, NULL, 0, NULL, (uintptr_t)tungsten_default_alloc);
}
typedef void (*RUBY_DATA_FUNC)(void *);
typedef struct rb_data_type_struct {
    const char *wrap_struct_name;
    struct {
        RUBY_DATA_FUNC dmark;
        RUBY_DATA_FUNC dfree;
        size_t (*dsize)(const void *);
        RUBY_DATA_FUNC dcompact;
        void *reserved[1];
    } function;
    const struct rb_data_type_struct *parent;
    void *data;
    VALUE flags;
} rb_data_type_t;
typedef struct RTypedData {
    const rb_data_type_t *type;
    void *data;
    RUBY_DATA_FUNC mark;
    RUBY_DATA_FUNC release;
} RTypedData;
#define RUBY_DEFAULT_FREE free
#define RUBY_TYPED_FREE_IMMEDIATELY 1
static inline uintptr_t tungsten_release_data(RTypedData *obj) {
    if (obj->data && obj->release) obj->release(obj->data);
    free(obj);
    return 0;
}
static inline uintptr_t tungsten_measure_data(RTypedData *obj) {
    if (obj->type && obj->type->function.dsize) return obj->type->function.dsize(obj->data);
    return 0;
}
static inline VALUE tungsten_wrap_data(VALUE klass, const rb_data_type_t *type, void *data,
                                       RUBY_DATA_FUNC mark, RUBY_DATA_FUNC release) {
    RTypedData *obj = (RTypedData *)calloc(1, sizeof(RTypedData));
    if (!obj) rb_raise(rb_eNoMemError, "out of memory");
    obj->data = data;
    obj->type = type;
    obj->mark = type ? type->function.dmark : mark;
    obj->release = type ? type->function.dfree : release;
    return tungsten_ruby_request("wrap", klass, NULL, (intptr_t)tungsten_measure_data, obj, (uintptr_t)tungsten_release_data);
}
#define TypedData_Wrap_Struct(klass, type, data) tungsten_wrap_data(klass, type, data, NULL, NULL)
#define Data_Wrap_Struct(klass, mark, release, data) tungsten_wrap_data(klass, NULL, data, mark, release)
static inline RTypedData *tungsten_data(VALUE obj) {
    return (RTypedData *)tungsten_ruby_request("wrapped", obj, NULL, 0, NULL, 0);
}
#define RTYPEDDATA(v) tungsten_data(v)
#define RTYPEDDATA_DATA(v) (RTYPEDDATA(v)->data)
#define DATA_PTR(v) RTYPEDDATA_DATA(v)
static inline int RTYPEDDATA_P(VALUE v) {
    RTypedData *d = tungsten_data(v);
    return d && d->type;
}
static inline void *rb_check_typeddata(VALUE obj, const rb_data_type_t *type) {
    RTypedData *d = tungsten_data(obj);
    if (d) {
        for (const rb_data_type_t *t = d->type; t; t = t->parent) {
            if (t == type) return d->data;
        }
    }
    rb_raise(rb_eTypeError, "wrong argument type (expected %s)", type->wrap_struct_name);
}
#define TypedData_Get_Struct(obj, ctype, type, out) ((out) = (ctype *)rb_check_typeddata(obj, type))
static inline void rb_check_type(VALUE obj, int type) {
    tungsten_ruby_request("check_type", obj, NULL, type, NULL, type == T_DATA && RTYPEDDATA_P(obj));
}
