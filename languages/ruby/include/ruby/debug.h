#pragma once
#include "ruby.h"

typedef struct rb_debug_inspector_struct {
    VALUE locations, frames;
} rb_debug_inspector_t;
typedef VALUE (*rb_debug_inspector_func_t)(const rb_debug_inspector_t *, void *);
static inline VALUE rb_debug_inspector_open(rb_debug_inspector_func_t fn, void *data) {
    VALUE snapshot = tungsten_ruby_request("debug_frames", Qnil, NULL, 0, NULL, 0);
    rb_debug_inspector_t inspector = {rb_ary_entry(snapshot, 0), rb_ary_entry(snapshot, 1)};
    return fn(&inspector, data);
}
static inline VALUE rb_debug_inspector_backtrace_locations(const rb_debug_inspector_t *dc) {
    return dc->locations;
}
static inline VALUE tungsten_debug_frame(const rb_debug_inspector_t *dc, long i, int field) {
    if (i < 0 || i >= RARRAY_LEN(dc->frames)) rb_raise(rb_eArgError, "invalid frame index");
    return rb_ary_entry(rb_ary_entry(dc->frames, i), field);
}
#define rb_debug_inspector_frame_self_get(dc, i) tungsten_debug_frame(dc, i, 0)
#define rb_debug_inspector_frame_class_get(dc, i) tungsten_debug_frame(dc, i, 1)
#define rb_debug_inspector_frame_binding_get(dc, i) tungsten_debug_frame(dc, i, 2)
#define rb_debug_inspector_frame_iseq_get(dc, i) tungsten_debug_frame(dc, i, 3)
