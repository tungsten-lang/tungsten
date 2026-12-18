#pragma once
typedef uintptr_t VALUE;
typedef uintptr_t ID;
#define Qfalse ((VALUE)0)
#define Qnil   ((VALUE)8)
#define Qtrue  ((VALUE)20)
#define Qundef ((VALUE)52)
#define NIL_P(v) ((VALUE)(v) == Qnil)
#define RTEST(v) (((VALUE)(v) & ~Qnil) != 0)
#define FIXNUM_P(v) (((VALUE)(v) & 1) != 0)
#define LONG2FIX(x) ((((VALUE)(x)) << 1) | 1)
#define INT2FIX(x) LONG2FIX(x)
#define INT2NUM(x) LONG2FIX((int)(x))
#define FIX2LONG(x) (((intptr_t)(x)) >> 1)
#define FIX2INT(x) NUM2INT(x)
#define FIX2UINT(x) NUM2UINT(x)
#define UINT2NUM(x) LONG2FIX((unsigned int)(x))
#define RBOOL(x) ((x) ? Qtrue : Qfalse)
