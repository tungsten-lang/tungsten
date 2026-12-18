#include "ruby.h"
#include <unistd.h>

/* Use the platform's own selectors for process and system limits. */
static VALUE etc_sysconf(VALUE self, VALUE selector) {
    long result = sysconf(NUM2INT(selector));
    return result == -1 ? Qnil : LONG2NUM(result);
}

static VALUE etc_nprocessors(VALUE self) {
    long result = sysconf(_SC_NPROCESSORS_ONLN);
    return LONG2NUM(result > 0 ? result : 1);
}

static VALUE etc_login(VALUE self) {
    const char *name = getlogin();
    return name ? rb_str_new_cstr(name) : Qnil;
}

void Init_etc(void) {
    VALUE mod = rb_define_module("EtcNative");
    rb_define_module_function(mod, "sysconf", etc_sysconf, 1);
    rb_define_module_function(mod, "nprocessors", etc_nprocessors, 0);
    rb_define_module_function(mod, "getlogin", etc_login, 0);
}
