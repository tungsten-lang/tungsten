#pragma once
static inline VALUE rb_funcall_with_block_kw(VALUE recv, ID method, int n, const VALUE *argv, VALUE block, int kw) {
    VALUE send[] = {method, block};
    return tungsten_ruby_request(kw ? "send_kw" : "send", recv, NULL, n, argv, (uintptr_t)send);
}
static inline VALUE rb_funcall_with_block(VALUE recv, ID method, int n, const VALUE *argv, VALUE block) {
    return rb_funcall_with_block_kw(recv, method, n, argv, block, RB_NO_KEYWORDS);
}
static inline VALUE rb_funcallv_kw(VALUE recv, ID method, int n, const VALUE *argv, int kw) {
    if (!kw) return rb_funcallv(recv, method, n, argv);
    VALUE send[] = {method, Qnil};
    return tungsten_ruby_request("private_send_kw", recv, NULL, n, argv, (uintptr_t)send);
}
static inline VALUE rb_call_super(int argc, const VALUE *argv) {
    return tungsten_ruby_request("super", Qnil, NULL, argc, argv, 0);
}
static inline VALUE rb_class_name(VALUE klass) { return tungsten_ruby_request("class_name", klass, NULL, 0, NULL, 0); }
#define rb_class_path rb_class_name
static inline const char *rb_class2name(VALUE klass) { return RSTRING_PTR(rb_class_name(klass)); }
static inline VALUE rb_path_to_class(VALUE path) { return rb_path2class(StringValueCStr(path)); }
static inline VALUE rb_class_get_superclass(VALUE mod) { return tungsten_ruby_request("superclass", mod, NULL, 0, NULL, 0); }
static inline VALUE rb_class_superclass(VALUE klass) { return rb_funcall(klass, rb_intern("superclass"), 0); }
static inline VALUE rb_class_real(VALUE klass) {
    return klass ? tungsten_ruby_request("class_real", klass, NULL, 0, NULL, 0) : 0;
}
static inline VALUE rb_class_new(VALUE super) { return tungsten_ruby_request("class_new", super, NULL, 0, NULL, 0); }
static inline VALUE rb_class_new_instance_kw(int argc, const VALUE *argv, VALUE klass, int kw) {
    return rb_funcallv_kw(klass, rb_intern("new"), argc, argv, kw);
}
static inline VALUE rb_class_new_instance(int argc, const VALUE *argv, VALUE klass) {
    return rb_class_new_instance_kw(argc, argv, klass, RB_NO_KEYWORDS);
}
static inline VALUE rb_define_class_id_under(VALUE owner, ID id, VALUE parent) {
    return rb_define_class_under(owner, rb_id2name(id), parent);
}
static inline void rb_include_module(VALUE klass, VALUE mod) { rb_funcall(klass, rb_intern("include"), 1, mod); }
static inline void rb_define_attr(VALUE klass, const char *name, int read, int write) {
    if (!read && !write) return;
    ID method = rb_intern(read ? (write ? "attr_accessor" : "attr_reader") : "attr_writer");
    rb_funcall(klass, method, 1, ID2SYM(rb_intern(name)));
}
static inline VALUE rb_cvar_defined(VALUE klass, ID id) {
    ID query = rb_intern(rb_is_instance_id(id) ? "instance_variable_defined?" : "class_variable_defined?");
    return rb_funcall(klass, query, 1, ID2SYM(id));
}
static inline VALUE rb_cvar_get(VALUE klass, ID id) {
    return rb_funcall(klass, rb_intern("class_variable_get"), 1, ID2SYM(id));
}
static inline void rb_cvar_set(VALUE klass, ID id, VALUE val) {
    rb_funcall(klass, rb_intern("class_variable_set"), 2, ID2SYM(id), val);
}
static inline VALUE rb_cv_get(VALUE klass, const char *var) { return rb_cvar_get(klass, rb_intern(var)); }
static inline void rb_cv_set(VALUE klass, const char *var, VALUE val) { rb_cvar_set(klass, rb_intern(var), val); }
#define rb_define_class_variable rb_cv_set
static inline VALUE rb_class_instance_methods(int n, const VALUE *args, VALUE klass) {
    return rb_funcallv(klass, rb_intern("instance_methods"), n, args);
}
static inline VALUE rb_class_private_instance_methods(int n, const VALUE *args, VALUE klass) {
    return rb_funcallv(klass, rb_intern("private_instance_methods"), n, args);
}
static inline VALUE rb_class_protected_instance_methods(int n, const VALUE *args, VALUE klass) {
    return rb_funcallv(klass, rb_intern("protected_instance_methods"), n, args);
}
static inline VALUE rb_class_public_instance_methods(int n, const VALUE *args, VALUE klass) {
    return rb_funcallv(klass, rb_intern("public_instance_methods"), n, args);
}

static inline VALUE rb_mod_ancestors(VALUE mod) { return rb_funcall(mod, rb_intern("ancestors"), 0); }
static inline void rb_alias(VALUE mod, ID dest, ID src) {
    rb_funcall(mod, rb_intern("alias_method"), 2, ID2SYM(dest), ID2SYM(src));
}
static inline void rb_define_alias(VALUE mod, const char *dest, const char *src) {
    rb_alias(mod, rb_intern(dest), rb_intern(src));
}
static inline void rb_undef(VALUE mod, ID name) { rb_funcall(mod, rb_intern("undef_method"), 1, ID2SYM(name)); }
static inline void rb_undef_method(VALUE mod, const char *name) {
    tungsten_ruby_request("undef_method", mod, name, 0, NULL, 0);
}
static inline void rb_define_global_const(const char *name, VALUE value) { rb_define_const(rb_cObject, name, value); }
static inline void rb_const_set(VALUE mod, ID name, VALUE value) {
    tungsten_ruby_request("const_set", mod, NULL, 0, &value, name);
}
static inline VALUE rb_const_get_at(VALUE mod, ID name) {
    return tungsten_ruby_request("const_get_at", mod, NULL, 0, NULL, name);
}
static inline VALUE rb_const_get_from(VALUE mod, ID name) {
    return tungsten_ruby_request("const_get_from", mod, NULL, 0, NULL, name);
}
static inline int rb_const_defined(VALUE mod, ID name) {
    return tungsten_ruby_request("const_defined", mod, NULL, 0, NULL, name);
}
static inline int rb_const_defined_at(VALUE mod, ID name) {
    return tungsten_ruby_request("const_defined_at", mod, NULL, 0, NULL, name);
}
