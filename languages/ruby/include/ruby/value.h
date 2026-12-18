#pragma once
enum ruby_value_type {
    T_NONE, T_OBJECT, T_CLASS, T_MODULE, T_FLOAT, T_STRING, T_REGEXP, T_ARRAY,
    T_HASH, T_STRUCT, T_BIGNUM, T_FILE, T_DATA, T_MATCH, T_COMPLEX, T_RATIONAL,
    T_NIL = 17, T_TRUE, T_FALSE, T_SYMBOL, T_FIXNUM, T_UNDEF
};
static inline int rb_type(VALUE v) {
    return v == Qundef ? T_UNDEF : (int)tungsten_ruby_request("type", v, NULL, 0, NULL, 0);
}
#define TYPE rb_type
#define BUILTIN_TYPE rb_type
#define RB_TYPE_P(v, type) (TYPE(v) == (type))
#define rb_type_p RB_TYPE_P
