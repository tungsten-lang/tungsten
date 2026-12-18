#pragma once
#include "ruby.h"
#define RUBY_DIGEST_API_VERSION 3
#define DIGEST_USE_RB_EXT_RESOLVE_SYMBOL 1
typedef int (*rb_digest_hash_init_func_t)(void *);
typedef void (*rb_digest_hash_update_func_t)(void *, unsigned char *, size_t);
typedef int (*rb_digest_hash_finish_func_t)(void *, unsigned char *);
typedef struct {
    int api_version;
    size_t digest_len, block_len, ctx_size;
    rb_digest_hash_init_func_t init_func;
    rb_digest_hash_update_func_t update_func;
    rb_digest_hash_finish_func_t finish_func;
} rb_digest_metadata_t;

static const rb_data_type_t tungsten_digest_type = { "digest/metadata", {NULL, NULL, NULL, NULL, {NULL}}, NULL, NULL, 0 };
static inline VALUE rb_digest_make_metadata(const rb_digest_metadata_t *info) {
    if (info->api_version != RUBY_DIGEST_API_VERSION) rb_raise(rb_eRuntimeError, "unsupported digest API version");
    return TypedData_Wrap_Struct(rb_cObject, &tungsten_digest_type, (void *)info);
}
static inline rb_digest_metadata_t *tungsten_digest_info(VALUE self) {
    VALUE klass = rb_obj_class(self);
    while (klass) {
        VALUE obj = rb_iv_get(klass, "metadata");
        if (RTYPEDDATA_P(obj) && !strcmp(RTYPEDDATA(obj)->type->wrap_struct_name, "digest/metadata"))
            return (rb_digest_metadata_t *)DATA_PTR(obj);
        klass = rb_class_get_superclass(klass);
    }
    return NULL;
}
static inline void *tungsten_digest_context(VALUE self) {
    VALUE data = rb_iv_get(self, "__digest_context__");
    if (!RTYPEDDATA(data)) rb_raise(rb_eRuntimeError, "digest not initialized");
    return DATA_PTR(data);
}
static inline void *tungsten_digest_allocate(VALUE self, size_t size) {
    void *ptr = calloc(1, size);
    if (!ptr) rb_raise(rb_eNoMemError, "out of memory");
    rb_iv_set(self, "__digest_context__", Data_Wrap_Struct(rb_cObject, NULL, free, ptr));
    tungsten_ruby_request("region", Qnil, NULL, size, ptr, 0);
    return ptr;
}
static VALUE tungsten_digest_setup(VALUE self) {
    rb_digest_metadata_t *info = tungsten_digest_info(self);
    if (!info) return Qfalse;
    void *ptr = tungsten_digest_allocate(self, info->ctx_size);
    if (!info->init_func(ptr)) rb_raise(rb_eRuntimeError, "digest initialization failed");
    rb_iv_set(self, "@block_length", SIZET2NUM(info->block_len));
    rb_iv_set(self, "@digest_length", SIZET2NUM(info->digest_len));
    return Qtrue;
}
static VALUE tungsten_digest_copy(VALUE self, VALUE original) {
    rb_digest_metadata_t *info = tungsten_digest_info(original);
    void *src = tungsten_digest_context(original);
    memcpy(tungsten_digest_allocate(self, info->ctx_size), src, info->ctx_size);
    return self;
}
static VALUE tungsten_digest_reset(VALUE self) {
    rb_digest_metadata_t *info = tungsten_digest_info(self);
    if (!info->init_func(tungsten_digest_context(self))) rb_raise(rb_eRuntimeError, "digest initialization failed");
    return self;
}
static VALUE tungsten_digest_update(VALUE self, VALUE str) {
    rb_digest_metadata_t *info = tungsten_digest_info(self);
    StringValue(str);
    info->update_func(tungsten_digest_context(self), (unsigned char *)RSTRING_PTR(str), RSTRING_LEN(str));
    return self;
}
static VALUE tungsten_digest_finish(VALUE self) {
    rb_digest_metadata_t *info = tungsten_digest_info(self);
    if (!info) rb_raise(rb_eRuntimeError, "digest metadata missing");
    VALUE result = rb_str_new(NULL, info->digest_len);
    if (!info->finish_func(tungsten_digest_context(self), (unsigned char *)RSTRING_PTR(result)))
        rb_raise(rb_eRuntimeError, "digest finalization failed");
    return result;
}
static inline VALUE rb_digest_namespace(void) {
    rb_require("digest");
    VALUE ns = rb_path2class("Digest");
    VALUE base = rb_const_get(ns, rb_intern("Base"));
    rb_define_private_method(base, "__digest_setup__", tungsten_digest_setup, 0);
    rb_define_private_method(base, "__digest_copy__", tungsten_digest_copy, 1);
    rb_define_private_method(base, "__digest_reset__", tungsten_digest_reset, 0);
    rb_define_private_method(base, "__digest_update__", tungsten_digest_update, 1);
    rb_define_private_method(base, "finish", tungsten_digest_finish, 0);
    return ns;
}
