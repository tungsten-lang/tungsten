#pragma once
#define FL_FREEZE ((VALUE)2048)
#define RUBY_FL_FREEZE FL_FREEZE
#define FL_USER0 ((VALUE)4096)
#define FL_SHAREABLE ((VALUE)256)
#define RBASIC_FLAGS(obj) tungsten_ruby_request("flags", (obj), NULL, 0, NULL, 0)
#define RBASIC_SET_FLAGS(obj, flags) tungsten_ruby_request("set_flags", (obj), NULL, 0, NULL, (flags))
#define RB_FL_TEST(obj, mask) (RBASIC_FLAGS(obj) & (mask))
#define RB_FL_SET(obj, mask) RBASIC_SET_FLAGS(obj, RBASIC_FLAGS(obj) | (mask))
#define RB_FL_UNSET(obj, mask) RBASIC_SET_FLAGS(obj, RBASIC_FLAGS(obj) & ~(mask))
#define FL_TEST RB_FL_TEST
#define RB_OBJ_FROZEN(obj) RB_FL_TEST(obj, FL_FREEZE)
static inline VALUE rb_special_const_p(VALUE obj) {
    return RBOOL(obj == Qfalse || obj == Qtrue || obj == Qnil || FIXNUM_P(obj) || SYMBOL_P(obj));
}
#define FL_ABLE(obj) (!RTEST(rb_special_const_p(obj)))
#define rb_class_of CLASS_OF
static inline VALUE rb_f_notimplement(int argc, VALUE *argv, VALUE self) {
    rb_raise(rb_eNotImpError, "method is not implemented");
}
static inline VALUE rb_obj_frozen_p(VALUE obj) { return RBOOL(RB_OBJ_FROZEN(obj)); }
static inline void rb_check_frozen(VALUE obj) { if (RB_OBJ_FROZEN(obj)) rb_error_frozen_object(obj); }
static inline VALUE rb_obj_alloc(VALUE klass) { return rb_funcall(klass, rb_intern("allocate"), 0); }
static inline void rb_obj_call_init(VALUE obj, int argc, const VALUE *argv) {
    tungsten_ruby_request("call_init", obj, NULL, argc, argv, 0);
}
static inline VALUE rb_obj_instance_eval(int n, const VALUE *argv, VALUE obj) {
    return tungsten_ruby_request("call_with_block", obj, NULL, n, argv, rb_intern("instance_eval"));
}
static inline VALUE rb_any_to_s(VALUE obj) { return tungsten_ruby_request("any_to_s", obj, NULL, 0, NULL, 0); }
static inline const char *rb_obj_classname(VALUE obj) { return rb_class2name(rb_obj_class(obj)); }
static inline VALUE rb_obj_instance_variables(VALUE obj) { return rb_funcall(obj, rb_intern("instance_variables"), 0); }
static inline VALUE rb_obj_dup(VALUE obj) { return rb_funcall(obj, rb_intern("dup"), 0); }
static inline VALUE rb_obj_freeze(VALUE obj) { return rb_funcall(obj, rb_intern("freeze"), 0); }
static inline VALUE rb_obj_id(VALUE obj) { return rb_funcall(obj, rb_intern("object_id"), 0); }
static inline VALUE rb_inspect(VALUE obj) { return rb_funcall(obj, rb_intern("inspect"), 0); }
static inline VALUE rb_obj_is_kind_of(VALUE obj, VALUE arg) { return rb_funcall(obj, rb_intern("kind_of?"), 1, arg); }
static inline VALUE rb_obj_is_instance_of(VALUE obj, VALUE arg) { return rb_funcall(obj, rb_intern("instance_of?"), 1, arg); }
static inline VALUE rb_obj_method(VALUE obj, VALUE arg) { return rb_funcall(obj, rb_intern("method"), 1, arg); }
static inline VALUE rb_extend_object(VALUE obj, VALUE arg) { return rb_funcall(obj, rb_intern("extend"), 1, arg); }
static inline int rb_obj_method_arity(VALUE obj, ID mid) { return rb_proc_arity(rb_obj_method(obj, ID2SYM(mid))); }
static inline int rb_obj_respond_to(VALUE obj, ID id, int all) {
    return RTEST(rb_funcall(obj, rb_intern("respond_to?"), 2, ID2SYM(id), RBOOL(all)));
}
static inline int rb_respond_to(VALUE obj, ID id) { return rb_obj_respond_to(obj, id, 0); }
static inline int rb_method_boundp(VALUE klass, ID mid, int exclude_private) {
    return (int)tungsten_ruby_request("bound", klass, rb_id2name(mid), exclude_private, NULL, 0);
}
static inline VALUE rb_require(const char *name) {
    return rb_funcall(rb_mKernel, rb_intern("require"), 1, rb_str_new_cstr(name));
}
static inline VALUE rb_equal(VALUE x, VALUE y) { return tungsten_ruby_request("equal", x, NULL, 0, NULL, y); }
static inline VALUE rb_class_inherited_p(VALUE mod, VALUE parent) {
    return tungsten_ruby_request("inherited", mod, NULL, 0, NULL, parent);
}

static inline VALUE rb_iv_get(VALUE obj, const char *name) {
    return tungsten_ruby_request("ivar_get", obj, name, 0, NULL, 0);
}
static inline VALUE rb_iv_set(VALUE obj, const char *name, VALUE v) {
    return tungsten_ruby_request("ivar_set", obj, name, 0, NULL, v);
}
static inline VALUE rb_ivar_get(VALUE obj, ID id) { return rb_iv_get(obj, rb_id2name(id)); }
#define rb_attr_get rb_ivar_get
static inline VALUE rb_ivar_set(VALUE obj, ID id, VALUE v) { return rb_iv_set(obj, rb_id2name(id), v); }
static inline VALUE rb_ivar_defined(VALUE obj, ID id) {
    return tungsten_ruby_request("ivar_defined", obj, rb_id2name(id), 0, NULL, 0);
}
static inline size_t rb_ivar_count(VALUE obj) { return RARRAY_LEN(rb_obj_instance_variables(obj)); }
static inline void rb_copy_generic_ivar(VALUE dst, VALUE src) {
    tungsten_ruby_request("copy_ivars", dst, NULL, 0, NULL, src);
}
static inline void rb_free_generic_ivar(VALUE obj) { tungsten_ruby_request("free_ivars", obj, NULL, 0, NULL, 0); }
static inline void rb_ivar_foreach(VALUE obj, int (*fn)(ID, VALUE, VALUE), VALUE arg) {
    VALUE pairs = tungsten_ruby_request("ivar_list", obj, NULL, 0, NULL, 0);
    long n = RARRAY_LEN(pairs);
    for (long i = 0; i < n; i += 2) {
        ID id = SYM2ID(rb_ary_entry(pairs, i));
        if (fn(id, rb_ary_entry(pairs, i + 1), arg) == ST_STOP) break;
    }
}
static inline VALUE rb_check_convert_type(VALUE obj, int type, const char *name, const char *method) {
    return tungsten_ruby_request("check_convert", obj, name, type, method, 0);
}
static inline VALUE rb_convert_type(VALUE obj, int type, const char *name, const char *method) {
    return tungsten_ruby_request("convert", obj, name, type, method, 0);
}
static inline VALUE rb_check_array_type(VALUE obj) { return rb_check_convert_type(obj, T_ARRAY, "Array", "to_ary"); }
static inline VALUE rb_check_string_type(VALUE obj) { return rb_check_convert_type(obj, T_STRING, "String", "to_str"); }
static inline VALUE rb_check_to_integer(VALUE obj, const char *method) {
    return tungsten_ruby_request("check_integer", obj, "Integer", T_FIXNUM, method, 0);
}
static inline VALUE rb_to_int(VALUE obj) { return tungsten_ruby_request("int_value", obj, NULL, 0, NULL, 0); }
static inline ID rb_to_id(VALUE obj) { return SYM2ID(rb_to_symbol(obj)); }
