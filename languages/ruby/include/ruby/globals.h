#pragma once
typedef VALUE rb_gvar_getter_t(ID, VALUE *);
typedef void rb_gvar_setter_t(VALUE, ID, VALUE *);
static inline void tungsten_global(const char *name, VALUE *slot, rb_gvar_getter_t *get, rb_gvar_setter_t *set, int kind) {
    uintptr_t hooks[] = {(uintptr_t)get, (uintptr_t)set};
    tungsten_ruby_request("define_global", Qnil, name, kind, slot, (uintptr_t)hooks);
}
#define rb_define_variable(name, slot) tungsten_global(name, slot, NULL, NULL, 0)
#define rb_define_readonly_variable(name, slot) tungsten_global(name, slot, NULL, NULL, 1)
#define rb_define_hooked_variable(name, slot, get, set) tungsten_global(name, slot, get, set, 0)
#define rb_define_virtual_variable(name, get, set) tungsten_global(name, NULL, get, set, 2)
static inline VALUE rb_gv_get(const char *name) { return tungsten_ruby_request("global_get", Qnil, name, 0, NULL, 0); }
static inline VALUE rb_gv_set(const char *name, VALUE val) { return tungsten_ruby_request("global_set", val, name, 0, NULL, 0); }
static inline VALUE rb_f_global_variables(void) { return rb_funcall(rb_mKernel, rb_intern("global_variables"), 0); }
static inline VALUE rb_lastline_get(void) { return rb_gv_get("$_"); }
static inline void rb_lastline_set(VALUE val) { rb_gv_set("$_", val); }
#define rb_stdin rb_gv_get("$stdin")
#define rb_stdout rb_gv_get("$stdout")
#define rb_stderr rb_gv_get("$stderr")
#define rb_defout rb_stdout
#define rb_fs rb_gv_get("$;")
#define rb_rs rb_gv_get("$/")
#define rb_default_rs rb_obj_freeze(rb_str_new_cstr("\n"))
#define rb_output_rs rb_gv_get("$\\")
#define rb_output_fs rb_gv_get("$,")
