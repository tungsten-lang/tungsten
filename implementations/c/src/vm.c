#include "tc.h"
#define W_AST_SCHEMA_INCLUDE_NAMES 1
#include "ast_schema_generated.h"
#include "wire_schema_table.h"
#include "w_lexchar_cache.inc"

#include <ctype.h>
#include <errno.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif
#include <time.h>
#include <unistd.h>

extern char **environ;

static __attribute__((noinline)) int64_t tc_host_cache_bytes_extern(TcValue arg) {
  int64_t val = 0;
#ifdef __APPLE__
  if (tc_kind(arg) == TC_VAL_STRING) {
    size_t nlen = tc_str_len(arg);
    const char *nptr = tc_str_bytes_only(arg);
    if (nlen == 15 && memcmp(nptr, "l1d_cache_bytes", 15) == 0) {
      int64_t v = 0; size_t len = sizeof(v);
      if (sysctlbyname("hw.perflevel0.l1dcachesize", &v, &len, NULL, 0) == 0 && v > 0) val = v;
      else { len = sizeof(v); if (sysctlbyname("hw.l1dcachesize", &v, &len, NULL, 0) == 0 && v > 0) val = v; }
    } else if (nlen == 14 && memcmp(nptr, "l2_cache_bytes", 14) == 0) {
      int64_t v = 0; size_t len = sizeof(v);
      if (sysctlbyname("hw.perflevel0.l2cachesize", &v, &len, NULL, 0) == 0 && v > 0) val = v;
      else { len = sizeof(v); if (sysctlbyname("hw.l2cachesize", &v, &len, NULL, 0) == 0 && v > 0) val = v; }
    } else if (nlen == 11 && memcmp(nptr, "cpus_per_l2", 11) == 0) {
      int64_t v = 0; size_t len = sizeof(v);
      if (sysctlbyname("hw.perflevel0.cpusperl2", &v, &len, NULL, 0) == 0 && v > 0) val = v;
      else {
        uint64_t cfg[8] = {0}; len = sizeof(cfg);
        if (sysctlbyname("hw.cacheconfig", cfg, &len, NULL, 0) == 0 && cfg[2] > 0) val = (int64_t)cfg[2];
      }
    }
  }
#else
  (void)arg;
#endif
  return val;
}

/* Forward declarations from node_arena.c — the C VM-side slab-AST
 * helpers that ccall_nobox dispatches to in vm_call_body.inc. */
WValue w_node_alloc(int64_t kind, int64_t sc);
WValue w_ast_bool_cached(int64_t truthy_01);
WValue w_node_field_load(WValue wnode, int64_t ivar_offset);
void   w_node_field_store(WValue wnode, int64_t ivar_offset, WValue value);
WValue w_wire_alloc(int64_t kind, int64_t field_count);
WValue w_wire_alloc_reserve(int64_t kind, int64_t field_count, int64_t spare_fields);
WValue w_wire_field_store_at(WValue wire, int64_t index, WValue sym, WValue value);
WValue w_wire_field_load(WValue wire, WValue sym);
WValue w_wire_field_load_nil(WValue wire, WValue sym);
int64_t w_wire_field_count(WValue wire);
WValue w_wire_field_symbol_at(WValue wire, int64_t index);
WValue w_wire_field_value_at(WValue wire, int64_t index);
WValue w_wire_field_store(WValue wire, WValue sym, WValue value);
int64_t w_wire_kind_extern(WValue wire);
int64_t w_is_wire_extern(WValue value);
WValue w_wire_sequence_alloc(int64_t count);
int64_t w_wire_sequence_size(WValue sequence);
WValue w_wire_sequence_get(WValue sequence, int64_t index);
WValue w_wire_sequence_set(WValue sequence, int64_t index, WValue value);
int64_t w_wire_store_reset(int64_t reserved);
int64_t w_wire_store_mark(void);
WValue w_wire_clone(WValue wire);

/* PR #3: sparse-store helpers (defined in runtime.c, linked into the
 * C VM). Mirror the prototype shape ccall_nobox dispatch in
 * vm_call_body.inc needs. */
WValue w_ast_sparse_set(WValue node, int64_t sym, WValue value);
WValue w_ast_sparse_get(WValue node, int64_t sym);
WValue w_ast_sparse_copy(WValue src_node, WValue dst_node);
WValue w_ast_analysis_set(WValue node, WValue value);
WValue w_ast_analysis_get(WValue node);
WValue w_ast_ivar_offsets_set(WValue node, WValue value);
WValue w_ast_ivar_offsets_get(WValue node);
WValue w_ast_ivar_count_set(WValue node, WValue value);
WValue w_ast_ivar_count_get(WValue node);
WValue w_ast_span_set(WValue node, WValue loc, WValue loc_end);
WValue w_ast_span_get_one(WValue node, int is_end);
int    w_ast_span_set_one(WValue node, int is_end, WValue value);
WValue w_node_compact_int_make(int64_t kind, int64_t val);
WValue w_ast_store_linearize(WValue root);

/* AST string-intern table (inline interned leaf kinds) — node_arena.c.
 * Bytes-based twins of runtime.c's w_ast_intern_node/w_ast_intern_str_of;
 * the ccall_nobox arm extracts string bytes itself. */
uint64_t w_ast_intern_node_bytes(int64_t kind, const char *bytes, size_t len,
                                 uint64_t strval);
uint64_t w_ast_intern_value_of(uint64_t node);

typedef struct {
  const TcChunk *chunk;
  size_t ip;
  TcValue stack[1024];
  size_t sp;
  TcValue *locals;
  TcRuntimeArray *argv;
  // Process-wide bootstrap option, read once before dispatch. Keeping it on
  // the VM avoids an out-of-line flag probe at every interpreted CALL.
  uint8_t fast_parse_enabled;
  // Status requested by Tungsten's `exit N`. The VM unwinds through its
  // ordinary cleanup path; main returns this value to the host process.
  int process_status;
  // saved_locals_pool: contiguous buffer of 2048 * saved_locals_stride
  // slots. Each slice is the packed saved snapshot for one frame.
  // Replaces per-call malloc/free of the save buffer (was ~30% of CPU
  // in profile from libsystem_malloc). Bumped from 256 once we let the
  // C VM run the actual recursive-descent compiler/lib/parser.w —
  // parsing the full compiler/tungsten.w nests deeper than 256.
  TcValue *saved_locals_pool;
  size_t saved_locals_stride;
  // Per-frame state packed AoS so a single call writes one cache line
  // instead of touching six parallel arrays. 32 bytes per frame; 2048
  // frames = 64KB total.
  struct {
    size_t return_ip;
    const TcFunction *function;
    TcValue return_override;
    uint8_t saved_locals_active;
    uint8_t has_return_override;
    uint8_t discard_return;
    uint8_t _pad[5];
  } frames[2048];
  size_t call_depth;
} TcVm;

static void runtime_array_free(TcRuntimeArray *array);
static TcRuntimeArray *runtime_array_new(size_t count, TcError *err);
static const char *value_type_name(TcValue value);

// GC removed. The bootstrap is short-running (one process, exits in seconds);
// previously the C VM kept linked lists of all live arrays/hashes/objects/
// ints/strings + mark/sweep + heap_bytes accounting + a per-1024-op trigger
// in the dispatch loop. With GC off (the default), all that machinery was
// pure overhead. Allocations now go straight to calloc and live until
// process exit.
//
// Global class-variable storage. Lazy-allocated on first CVAR_SET. See
// TC_OP_CVAR_* in tc.h for the per-class scoping caveat.
static TcRuntimeHash *cvar_table = NULL;

// Pre-interned builtin method names. The L_CALL handler matches on
// these via pointer equality against the call's TC_VAL_SYMBOL name —
// every call name routes through the same global intern table at
// emit-time, so a hit means "this is the canonical pointer for
// `size`/`[]`/whatever". One load + one compare replaces the
// `name_len == N && memcmp(...)` chain.
//
// All NULL until first vm_run, then populated once.
#define BUILTIN_NAMES \
  X(BRACKETS,       "[]")            \
  X(BRACKETS_SET,   "[]=")           \
  X(LSHIFT,         "<<")            \
  X(RSHIFT,         ">>")            \
  X(SIZE,           "size")          \
  X(TYPE,           "type")          \
  X(PUSH,           "push")          \
  X(POP,            "pop")           \
  X(SHIFT,          "shift")         \
  X(UNSHIFT,        "unshift")       \
  X(DELETE,         "delete")        \
  X(TO_S,           "to_s")          \
  X(TO_I,           "to_i")          \
  X(TO_SYM,         "to_sym")        \
  X(ORD,            "ord")           \
  X(CHR,            "chr")           \
  X(CHARS,          "chars")         \
  X(BYTES,          "bytes")         \
  X(SLICE,          "slice")         \
  X(STRIP,          "strip")         \
  X(DOWNCASE,       "downcase")      \
  X(UPCASE,         "upcase")        \
  X(REPLACE,        "replace")       \
  X(GSUB,           "gsub")          \
  X(SPLIT,          "split")         \
  X(JOIN,           "join")          \
  X(INDEX,          "index")         \
  X(RINDEX,         "rindex")        \
  X(STARTS_WITH_Q,  "starts_with?")  \
  X(ENDS_WITH_Q,    "ends_with?")    \
  X(INCLUDE_Q,      "include?")      \
  X(EMPTY_Q,        "empty?")        \
  X(HAS_KEY_Q,      "has_key?")      \
  X(KEY_Q,          "key?")          \
  X(KEYS,           "keys")          \
  X(VALUES,         "values")        \
  X(MERGE,          "merge")         \
  X(FIRST,          "first")         \
  X(LAST,           "last")          \
  X(SORT,           "sort")          \
  X(LCHS,           "lchs")          \
  X(APPEND,         "append")        \
  X(CONCAT,         "concat")        \
  X(ARGV,           "argv")          \
  X(EXIT,           "exit")          \
  X(ENV,            "env")           \
  X(CLOCK,          "clock")         \
  X(FILE_Q,         "file?")         \
  X(FILE_MTIME_NS,  "file_mtime_ns") \
  X(FILE_STAT_DATA, "file_stat_data") \
  X(DIGEST_FILE64,  "digest_file64") \
  X(SYSTEM,         "system")        \
  X(CAPTURE,        "capture")       \
  X(READ_FILE,      "read_file")     \
  X(WRITE_FILE,     "write_file")    \
  X(STRING_BUFFER,  "StringBuffer")  \
  X(RUNTIME_IDENTITY, "runtime_identity") \
  X(WYHASH64_HEX_STRING, "wyhash64_hex_string") \
  X(LOAD_PROGRAM_AST, "load_program_ast")            \
  X(RAISE,          "raise")          \
  X(KIND,           "kind")           \
  X(LOC,            "loc")            \
  X(LOC_END,        "loc_end")        \
  X(LINE,           "line")           \
  X(COL,            "col")            \
  X(END_LINE,       "end_line")       \
  X(END_COL,        "end_col")        \
  X(SPAN_LENGTH,    "span_length")    \
  X(LOWERING_ANALYSIS, "lowering_analysis") \
  X(LOWERING_ANALYSIS_SET, "lowering_analysis=") \
  X(FREEZE,         "freeze")         \
  X(FROZEN_Q,       "frozen?")        \
  X(LLVM_SAFE_NAME, "llvm_safe_name") \
  X(CCALL,          "ccall")          \
  X(CCALL_NOBOX,    "ccall_nobox")    \
  X(CCALL_RAWARGS,  "ccall_rawargs")

#define X(c_name, str) static const char *NAME_##c_name = NULL;
BUILTIN_NAMES
#undef X

static TcValue SYM_NODE = W_NIL;
static TcValue SYM_VALUE = W_NIL;
static TcValue SYM_TEMP = W_NIL;
static TcValue SYM_INDEX = W_NIL;
static TcValue SYM_LOWERING_ANALYSIS = W_NIL;
static TcValue SYM_IVAR_OFFSETS = W_NIL;
static TcValue SYM_IVAR_COUNT = W_NIL;
static TcValue SYM_LOC = W_NIL;
static TcValue SYM_LOC_END = W_NIL;
static TcValue SYM_LINE = W_NIL;
static TcValue SYM_COL = W_NIL;
static TcValue SYM_OP = W_NIL;
static TcValue SYM_TYPE = W_NIL;
static TcValue SYM_BLOCKS = W_NIL;
static TcValue SYM_INSTRUCTIONS = W_NIL;
static TcValue SYM_NEXT_TEMP = W_NIL;
static TcValue SYM_I64 = W_NIL;
static TcValue SYM_RAW_I64 = W_NIL;
static TcValue SYM_RAW_INT = W_NIL;
static TcValue SYM_U64 = W_NIL;
static TcValue SYM_RAW_U64 = W_NIL;
static TcValue SYM_I128 = W_NIL;
static TcValue SYM_RAW_I128 = W_NIL;
static TcValue SYM_U128 = W_NIL;
static TcValue SYM_RAW_U128 = W_NIL;

static TcValue TYPE_STR_NIL = W_NIL;
static TcValue TYPE_STR_BOOL = W_NIL;
static TcValue TYPE_STR_INT = W_NIL;
static TcValue TYPE_STR_ARRAY = W_NIL;
static TcValue TYPE_STR_WVALUE = W_NIL;
static TcValue TYPE_STR_STRING = W_NIL;
static TcValue TYPE_STR_SYMBOL = W_NIL;
static TcValue TYPE_STR_RANGE = W_NIL;
static TcValue TYPE_STR_HASH = W_NIL;
static TcValue TYPE_STR_OBJECT = W_NIL;

static TcValue g_ast_kind_sym[W_AST_KIND_MAX + 1];
static TcValue g_ast_field_sym[W_AST_KIND_MAX + 1][10];
static TcValue g_vm_wire_field_sym[W_WIRE_SCHEMA_MAX_KIND][W_WIRE_SCHEMA_MAX_FIELDS];
static const char *g_ast_kind_hash_keys[512];
static uint16_t g_ast_kind_hash_ids[512];
static TcValue g_temp_strs[1024];

static int make_static_type_str(const char *lit, TcValue *out, TcError *err) {
  size_t len = strlen(lit);
  char *copy = tc_heap_string_alloc(len, 1, err);
  if (!copy) return 0;
  memcpy(copy, lit, len);
  *out = tc_box_string_bytes(copy, len, 0);
  return 1;
}

static int intern_sym_const(const char *s, size_t len, TcValue *out) {
  const char *p = tc_intern(s, len);
  if (!p) return 0;
  *out = tc_box_symbol_bytes(p, len, 0);
  return 1;
}

TC_ALWAYS_INLINE int is_llvm_safe_ascii(TcValue v) {
  if (tc_kind(v) != TC_VAL_STRING) return 0;
  const char *s = tc_str_bytes_only(v);
  size_t n = tc_str_len(v);
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)s[i];
    int ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
             (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '$' || c == '-';
    if (!ok) return 0;
    if (c == '_' && i + 8 < n && s[i + 1] == 'u' && s[i + 8] == '_') {
      int hex = 1;
      for (size_t j = i + 2; j < i + 8; j++) {
        unsigned char hc = (unsigned char)s[j];
        if (!((hc >= '0' && hc <= '9') || (hc >= 'a' && hc <= 'f'))) { hex = 0; break; }
      }
      if (hex) return 0;
    }
  }
  return 1;
}

static int builtin_names_ready = 0;
static int intern_builtin_names(TcError *err) {
#define X(c_name, str)                                      \
  do {                                                      \
    NAME_##c_name = tc_intern(str, sizeof(str) - 1);        \
    if (!NAME_##c_name) {                                   \
      tc_error_set(err, "builtin name intern failed: " str); \
      return 0;                                             \
    }                                                       \
  } while (0);
  BUILTIN_NAMES
#undef X
  if (!intern_sym_const("node", 4, &SYM_NODE) ||
      !intern_sym_const("value", 5, &SYM_VALUE) ||
      !intern_sym_const("temp", 4, &SYM_TEMP) ||
      !intern_sym_const("index", 5, &SYM_INDEX) ||
      !intern_sym_const("lowering_analysis", 17, &SYM_LOWERING_ANALYSIS) ||
      !intern_sym_const("ivar_offsets", 12, &SYM_IVAR_OFFSETS) ||
      !intern_sym_const("ivar_count", 10, &SYM_IVAR_COUNT) ||
      !intern_sym_const("op", 2, &SYM_OP) ||
      !intern_sym_const("type", 4, &SYM_TYPE) ||
      !intern_sym_const("blocks", 6, &SYM_BLOCKS) ||
      !intern_sym_const("instructions", 12, &SYM_INSTRUCTIONS) ||
      !intern_sym_const("next_temp", 9, &SYM_NEXT_TEMP) ||
      !intern_sym_const("i64", 3, &SYM_I64) ||
      !intern_sym_const("raw_i64", 7, &SYM_RAW_I64) ||
      !intern_sym_const("raw_int", 7, &SYM_RAW_INT) ||
      !intern_sym_const("u64", 3, &SYM_U64) ||
      !intern_sym_const("raw_u64", 7, &SYM_RAW_U64) ||
      !intern_sym_const("i128", 4, &SYM_I128) ||
      !intern_sym_const("raw_i128", 8, &SYM_RAW_I128) ||
      !intern_sym_const("u128", 4, &SYM_U128) ||
      !intern_sym_const("raw_u128", 8, &SYM_RAW_U128)) {
    tc_error_set(err, "builtin symbol intern failed");
    return 0;
  }
  SYM_LOC = tc_box_symbol_bytes(NAME_LOC, 3, 0);
  SYM_LOC_END = tc_box_symbol_bytes(NAME_LOC_END, 7, 0);
  SYM_LINE = tc_box_symbol_bytes(NAME_LINE, 4, 0);
  SYM_COL = tc_box_symbol_bytes(NAME_COL, 3, 0);

  for (int ti = 0; ti < 1024; ti++) {
    char tbuf[16];
    snprintf(tbuf, sizeof(tbuf), "%%t%d", ti);
    if (!make_static_type_str(tbuf, &g_temp_strs[ti], err)) return 0;
  }

  if (!make_static_type_str("NilClass", &TYPE_STR_NIL, err) ||
      !make_static_type_str("Boolean", &TYPE_STR_BOOL, err) ||
      !make_static_type_str("Int", &TYPE_STR_INT, err) ||
      !make_static_type_str("Array", &TYPE_STR_ARRAY, err) ||
      !make_static_type_str("WValue", &TYPE_STR_WVALUE, err) ||
      !make_static_type_str("String", &TYPE_STR_STRING, err) ||
      !make_static_type_str("Symbol", &TYPE_STR_SYMBOL, err) ||
      !make_static_type_str("Range", &TYPE_STR_RANGE, err) ||
      !make_static_type_str("Hash", &TYPE_STR_HASH, err) ||
      !make_static_type_str("Object", &TYPE_STR_OBJECT, err)) {
    return 0;
  }

  memset(g_ast_kind_hash_keys, 0, sizeof(g_ast_kind_hash_keys));
  memset(g_ast_kind_hash_ids, 0, sizeof(g_ast_kind_hash_ids));
  for (int k = 1; k <= (int)W_AST_KIND_MAX; k++) {
    const char *kname = W_AST_KIND_NAME[k];
    if (kname) {
      /* KIND_RETURN_NIL (19) shares the public :return symbol with KIND_RETURN
       * (ast.w ReturnNil / runtime.c w_ast_syms_init), while the reverse
       * lookup table keeps "return_nil" -> 19 distinct from "return" -> 101. */
      const char *pub_name = W_AST_KIND_PUBLIC_NAME[k];
      size_t pub_len = strlen(pub_name);
      const char *ki = tc_intern(pub_name, pub_len);
      if (!ki) return 0;
      g_ast_kind_sym[k] = tc_box_symbol_bytes(ki, pub_len, 0);
      size_t klen = strlen(kname);
      uint64_t kh = 14695981039346656037ULL;
      for (size_t bi = 0; bi < klen; bi++) {
        kh ^= (uint8_t)kname[bi];
        kh *= 1099511628211ULL;
      }
      uint32_t kslot = (uint32_t)kh & 511u;
      while (g_ast_kind_hash_keys[kslot] != NULL) {
        kslot = (kslot + 1u) & 511u;
      }
      g_ast_kind_hash_keys[kslot] = kname;
      g_ast_kind_hash_ids[kslot] = (uint16_t)k;
    }
    for (uint8_t fi = 0; fi < W_AST_KIND_FIELD_COUNT[k]; fi++) {
      const char *fname = W_AST_KIND_FIELDS[k][fi];
      if (fname) {
        size_t flen = strlen(fname);
        const char *f_intern = tc_intern(fname, flen);
        if (!f_intern) return 0;
        g_ast_field_sym[k][fi] = tc_box_symbol_bytes(f_intern, flen, 0);
      }
    }
  }

  for (int k = 1; k < W_WIRE_SCHEMA_MAX_KIND; k++) {
    if (!g_wire_kind_schemas[k].is_schema) continue;
    for (uint8_t fi = 0; fi < g_wire_kind_schemas[k].fixed_count; fi++) {
      const char *fname = g_wire_kind_schemas[k].field_names[fi];
      if (fname) {
        size_t flen = strlen(fname);
        const char *f_intern = tc_intern(fname, flen);
        if (!f_intern) return 0;
        g_vm_wire_field_sym[k][fi] = tc_box_symbol_bytes(f_intern, flen, 0);
      }
    }
  }

  builtin_names_ready = 1;
  return 1;
}

static inline int ast_schema_kind_for_name(const char *bytes, size_t len) {
  if (!bytes || len == 0) return 0;
  uint64_t kh = 14695981039346656037ULL;
  for (size_t bi = 0; bi < len; bi++) {
    kh ^= (uint8_t)bytes[bi];
    kh *= 1099511628211ULL;
  }
  uint32_t kslot = (uint32_t)kh & 511u;
  while (g_ast_kind_hash_keys[kslot] != NULL) {
    const char *cand = g_ast_kind_hash_keys[kslot];
    if (strlen(cand) == len && memcmp(cand, bytes, len) == 0) {
      return (int)g_ast_kind_hash_ids[kslot];
    }
    kslot = (kslot + 1u) & 511u;
  }
  return 0;
}
static int value_text_eq(TcValue value, const char *text) {
  size_t len = strlen(text);
  return (tc_kind(value) == TC_VAL_STRING || tc_kind(value) == TC_VAL_SYMBOL) &&
         tc_str_len(value) == len &&
         memcmp(tc_str_bytes_only(value), text, len) == 0;
}

static int hash_has_key_text(TcRuntimeHash *hash, const char *text) {
  for (uint32_t i = 0; i < hash->used; i++) {
    TcValue k = hash->keys[i];
    if (k == TC_HASH_TOMBSTONE) continue;
    if (value_text_eq(k, text)) return 1;
  }
  return 0;
}

/* Bootstrap ranges are hashes: {__range__: true, from, to, exclusive}
 * or the interpreter shape {rt: :range}. type() reports Range. */
static int hash_is_range(TcRuntimeHash *hash) {
  if (!hash) return 0;
  if (hash->flags & TC_HASH_FLAG_RANGE_CHECKED) {
    return (hash->flags & TC_HASH_FLAG_IS_RANGE) != 0;
  }
  int is_r = 0;
  if (hash_has_key_text(hash, "__range__")) {
    is_r = 1;
  } else {
    for (uint32_t i = 0; i < hash->used; i++) {
      TcValue k = hash->keys[i];
      if (k == TC_HASH_TOMBSTONE) continue;
      if (value_text_eq(k, "rt") && value_text_eq(hash->values[i], "range")) {
        is_r = 1;
        break;
      }
    }
  }
  hash->flags |= TC_HASH_FLAG_RANGE_CHECKED | (is_r ? TC_HASH_FLAG_IS_RANGE : 0);
  return is_r;
}

static int object_is_class(TcRuntimeObject *object, const char *class_name, size_t class_name_len) {
  // class_name on the object is always an interned bytes pointer
  // (see runtime_object_new), so callers passing the matching interned
  // bytes get a single ptr-equality test. Fall back to memcmp for the
  // few sites that pass string literals like "StringBuffer" — the
  // string-literal pointer isn't interned.
  if (!object || object->class_name_len != class_name_len) return 0;
  if (object->class_name == class_name) return 1;
  return memcmp(object->class_name, class_name, class_name_len) == 0;
}

static char *heap_string_alloc(size_t len, TcError *err) {
  return tc_heap_string_alloc(len, 0, err);
}

char *tc_heap_string_alloc(size_t len, int interned, TcError *err) {
  size_t size = sizeof(TcHeapString) + len + 1;
  TcHeapString *string = (TcHeapString *)malloc(size);
  if (!string) {
    tc_error_set(err, "string allocation failed");
    return NULL;
  }
  string->len = len;
  string->cached_hash = 0;
  string->interned = interned ? 1 : 0;
  string->bytes[len] = '\0';
  return string->bytes;
}

// No-GC mode: free transients (not interned, never freed); free everything
// else opportunistically when callers explicitly release.
void tc_heap_string_release(const char *bytes) {
  if (!bytes) return;
  TcHeapString *string = tc_heap_string_header(bytes);
  if (string->interned) return;
  free(string);
}

static inline uint32_t read_u32_at(const uint8_t *p) {
  // Unaligned 32-bit read. clang/gcc lower this to a single ldr/movl on
  // arm64/x86_64 — vs the 4-ldrb sequence the byte-OR pattern produced
  // even at -O3 (chunk->code is byte-aligned, so the compiler can't
  // coalesce without the explicit memcpy).
  uint32_t v;
  __builtin_memcpy(&v, p, sizeof(v));
  return v;
}

static uint32_t read_u32(TcVm *vm) {
  uint32_t value = read_u32_at(&vm->chunk->code[vm->ip]);
  vm->ip += 4;
  return value;
}

static int push(TcVm *vm, TcValue value, TcError *err) {
  if (vm->sp >= sizeof(vm->stack) / sizeof(vm->stack[0])) {
    tc_error_set(err, "VM stack overflow");
    return 0;
  }
  vm->stack[vm->sp++] = value;
  return 1;
}

static TcValue pop(TcVm *vm) {
  if (vm->sp == 0) return tc_box_nil();
  return vm->stack[--vm->sp];
}

// Out-of-line so tc_box_int can spill to a TcHeapInt when the value
// doesn't fit in W_TAG_INT's 48-bit signed payload. The compiler's
// runtime_types.w defines NaN-boxing tag constants that exceed this
// range (w_tag_int = 0xFFFA000000000000 etc.); without the spill they
// silently truncate to 0 in w_box_int and the lowering's `v |= w_tag_*`
// produces unboxed payloads that segfault at runtime.
TcValue tc_box_int_slow(int64_t value) {
  TcHeapInt *box = (TcHeapInt *)calloc(1, sizeof(TcHeapInt));
  if (!box) return W_NIL;
  box->value = value;
  return w_box_ptr(box, TC_TAG_HEAP_INT);
}

TC_ALWAYS_INLINE TcValue int_value(int64_t value) {
  return tc_box_int(value);
}

// Both inline (W_TAG_INT) and heap-boxed (TC_TAG_HEAP_INT) ints answer
// "yes" to value_is_int — consumers don't care which encoding holds it.
// The accessor in tc.h reads the right one.
static inline int value_is_int(TcValue value) {
  if (w_is_int(value)) return 1;
  return (value & W_TAG_MASK) == 0 && (value & 0xFU) == TC_TAG_HEAP_INT;
}
static inline int64_t value_as_int(TcValue value) { return tc_as_int(value); }
// Machine integers wrap. C leaves signed overflow and the left shift of a
// negative number undefined, so compute unsigned.
static inline int64_t wrap_add(int64_t a, int64_t b) { return (int64_t)((uint64_t)a + (uint64_t)b); }
static inline int64_t wrap_sub(int64_t a, int64_t b) { return (int64_t)((uint64_t)a - (uint64_t)b); }
static inline int64_t wrap_mul(int64_t a, int64_t b) { return (int64_t)((uint64_t)a * (uint64_t)b); }
static inline int64_t wrap_shl(int64_t a, int64_t n) { return (int64_t)((uint64_t)a << (n & 63)); }

// Stage-0 mirror of runtime.c:w_content_temp_ordinal. Content hashing uses
// dense %tN ordinals for lowering temporaries and a Hash only for named or
// legacy values. Keep the spelling parser identical across bootstrap stages so
// stage 1 and stage 2 emit byte-identical content hashes.
static int64_t content_temp_ordinal(TcValue name) {
  if (tc_kind(name) != TC_VAL_STRING) return -1;
  const char *text = tc_str_bytes_only(name);
  size_t len = tc_str_len(name);
  if (len < 3 || text[0] != '%' || text[1] != 't') return -1;
  uint64_t value = 0;
  for (size_t i = 2; i < len; i++) {
    unsigned digit = (unsigned)(text[i] - '0');
    if (digit > 9 || value > (uint64_t)INT32_MAX / 10u) return -1;
    value = value * 10u + digit;
    if (value > INT32_MAX) return -1;
  }
  return (int64_t)value;
}

static const char *current_function_name(const TcVm *vm, size_t ip, size_t *len_out) {
  const TcFunction *best = NULL;
  for (size_t i = 0; i < vm->chunk->function_count; i++) {
    const TcFunction *fn = &vm->chunk->functions[i];
    if (fn->entry <= ip && (!best || fn->entry >= best->entry)) best = fn;
  }
  if (!best) {
    *len_out = 5;
    return "<top>";
  }
  *len_out = best->name_len;
  return best->name;
}

static const char *frame_function_name(const TcVm *vm, size_t back, size_t *len_out) {
  if (vm->call_depth <= back) {
    *len_out = 5;
    return "<top>";
  }
  const TcFunction *fn = vm->frames[vm->call_depth - 1 - back].function;
  if (!fn) {
    *len_out = 5;
    return "<top>";
  }
  *len_out = fn->name_len;
  return fn->name;
}

TC_ALWAYS_INLINE int falsey(TcValue value) {
  return value == W_NIL || value == W_FALSE;
}

TC_ALWAYS_INLINE int value_equal(TcValue a, TcValue b) {
  // Almost every WValue kind has canonical bit identity: singletons,
  // inline ints, packed values, arrays/hashes/objects, and interned symbols.
  // Only stringy values, heap ints, and scalar AST wrappers need content
  // comparison after this raw-value miss. Staying on raw tags here avoids
  // two tc_kind calls in this very hot hash-probe/equality path.
  if (a == W_BIASED_NAN || b == W_BIASED_NAN) return 0;
  if (a == b) return 1;
  if (w_is_string(a) && w_is_string(b)) {
    size_t la = tc_str_len(a);
    if (la != tc_str_len(b)) return 0;
    const char *ba = tc_str_bytes_only(a);
    const char *bb = tc_str_bytes_only(b);
    return ba == bb || memcmp(ba, bb, la) == 0;
  }
  if (w_is_symbol(a) && w_is_symbol(b)) {
    const char *ba = tc_str_bytes_only(a);
    const char *bb = tc_str_bytes_only(b);
    if (ba == bb) return 1;
    size_t la = tc_str_len(a);
    return la == tc_str_len(b) && memcmp(ba, bb, la) == 0;
  }

  // Different inline/packed values are already known unequal. Heap-backed
  // values also compare by identity except for bigint contents and the
  // bootstrap parser's scalar AST wrappers.
  if (!w_is_obj(a) || !w_is_obj(b) || w_subtag(a) != w_subtag(b)) return 0;
  if (w_subtag(a) == TC_TAG_HEAP_INT) {
    return tc_as_int(a) == tc_as_int(b);
  }
  if (w_subtag(a) != TC_TAG_AST) return 0;

  TcAstValue *ast_a = tc_as_ast_ptr(&a);
  TcAstValue *ast_b = tc_as_ast_ptr(&b);
  if (ast_a->kind != ast_b->kind) return 0;
  switch (ast_a->kind) {
    case TC_AST_NIL:
      return 1;
    case TC_AST_BOOL:
      return ast_a->as.boolean == ast_b->as.boolean;
    case TC_AST_INT:
      return ast_a->as.integer == ast_b->as.integer;
    case TC_AST_STRING:
    case TC_AST_SYMBOL:
      if (ast_a->as.string.bytes == ast_b->as.string.bytes &&
          ast_a->as.string.len == ast_b->as.string.len) return 1;
      return ast_a->as.string.len == ast_b->as.string.len &&
             memcmp(ast_a->as.string.bytes, ast_b->as.string.bytes,
                    ast_a->as.string.len) == 0;
    case TC_AST_ARRAY:
      return ast_a->as.array == ast_b->as.array;
    case TC_AST_HASH:
      return ast_a->as.hash == ast_b->as.hash;
  }
  return 0;
}

static int value_text_compare(TcValue a, TcValue b, int *cmp_out) {
  if (!((tc_kind(a) == TC_VAL_STRING || tc_kind(a) == TC_VAL_SYMBOL) &&
        (tc_kind(b) == TC_VAL_STRING || tc_kind(b) == TC_VAL_SYMBOL))) {
    return 0;
  }
  size_t min = tc_str_len(a) < tc_str_len(b) ? tc_str_len(a) : tc_str_len(b);
  int cmp = min > 0 ? memcmp(tc_str_bytes_only(a), tc_str_bytes_only(b), min) : 0;
  if (cmp == 0) {
    if (tc_str_len(a) < tc_str_len(b)) cmp = -1;
    else if (tc_str_len(a) > tc_str_len(b)) cmp = 1;
  }
  *cmp_out = cmp;
  return 1;
}

static int make_string_value(const char *bytes, size_t len, TcValue *out, TcError *err) {
  /* Lexer#chars and String#[] create millions of immutable one-character
   * strings while compiling the compiler. Reuse one interned value for each
   * ASCII byte instead of allocating a TcHeapString for every occurrence. */
  if (len == 1 && (unsigned char)bytes[0] < 128) {
    static TcValue ascii_values[128];
    static uint8_t ascii_ready[128];
    unsigned char ch = (unsigned char)bytes[0];
    if (!ascii_ready[ch]) {
      // Keep a dedicated string header. tc_intern is shared with symbols,
      // whose hash adds a type salt to the header's cached_hash; sharing that
      // header would make string/symbol hash results depend on lookup order.
      char *copy = tc_heap_string_alloc(1, 1, err);
      if (!copy) return 0;
      copy[0] = (char)ch;
      ascii_values[ch] = tc_box_string_bytes(copy, 1, 0);
      ascii_ready[ch] = 1;
    }
    if (ascii_ready[ch]) {
      *out = ascii_values[ch];
      return 1;
    }
  }
  char *copy = heap_string_alloc(len, err);
  if (!copy) return 0;
  if (len > 0) memcpy(copy, bytes, len);
  *out = tc_box_string_bytes(copy, len, 1);
  return 1;
}

/* Match core/runtime/os.w's w_sysctl_str, including nil for a missing key.
 * The bootstrap compiler must be able to read the CPU brand without a shell. */
static int tc_sysctl_str(const char *name, TcValue *out, TcError *err) {
#ifdef __APPLE__
  char buf[256];
  size_t len = sizeof(buf);
  if (sysctlbyname(name, buf, &len, NULL, 0) == 0 && len > 0) {
    return make_string_value(buf, strnlen(buf, len), out, err);
  }
#else
  (void)name;
  (void)err;
#endif
  *out = tc_box_nil();
  return 1;
}

static uint64_t tc_wy_read_u32(const unsigned char *bytes, size_t offset) {
  return ((uint64_t)bytes[offset]) |
         ((uint64_t)bytes[offset + 1] << 8) |
         ((uint64_t)bytes[offset + 2] << 16) |
         ((uint64_t)bytes[offset + 3] << 24);
}

static uint64_t tc_wy_read_u64(const unsigned char *bytes, size_t offset) {
  uint64_t value = 0;
  for (size_t i = 0; i < 8; i++) value |= (uint64_t)bytes[offset + i] << (i * 8);
  return value;
}

static uint64_t tc_wy_mix(uint64_t a, uint64_t b) {
  __uint128_t product = (__uint128_t)a * (__uint128_t)b;
  return (uint64_t)product ^ (uint64_t)(product >> 64);
}

static uint64_t tc_wyhash64_bytes(const unsigned char *bytes, size_t len) {
  const uint64_t s1 = 0xe7037ed1a0b428dbULL;
  const uint64_t s2 = 0x8ebc6af09c88c6e3ULL;
  const uint64_t s3 = 0x589965cc75374cc3ULL;
  uint64_t seed = 0x1234567890abcdefULL;
  uint64_t a = 0;
  uint64_t b = 0;

  if (len <= 16) {
    if (len >= 4) {
      size_t head_offset = (len >> 3) << 2;
      size_t tail_offset = len - 4;
      size_t tail_head_offset = len - 4 - head_offset;
      a = (tc_wy_read_u32(bytes, 0) << 32) | tc_wy_read_u32(bytes, head_offset);
      b = (tc_wy_read_u32(bytes, tail_offset) << 32) | tc_wy_read_u32(bytes, tail_head_offset);
    } else if (len > 0) {
      a = ((uint64_t)bytes[0] << 16) |
          ((uint64_t)bytes[len >> 1] << 8) |
          (uint64_t)bytes[len - 1];
    }
  } else {
    size_t i = len;
    size_t offset = 0;
    if (i > 48) {
      uint64_t s0v = seed;
      uint64_t s1v = seed;
      uint64_t s2v = seed;
      while (i > 48) {
        uint64_t d0 = tc_wy_read_u64(bytes, offset);
        uint64_t d1 = tc_wy_read_u64(bytes, offset + 8);
        uint64_t d2 = tc_wy_read_u64(bytes, offset + 16);
        uint64_t d3 = tc_wy_read_u64(bytes, offset + 24);
        uint64_t d4 = tc_wy_read_u64(bytes, offset + 32);
        uint64_t d5 = tc_wy_read_u64(bytes, offset + 40);
        s0v = tc_wy_mix(d0 ^ s1, d1 ^ s0v);
        s1v = tc_wy_mix(d2 ^ s2, d3 ^ s1v);
        s2v = tc_wy_mix(d4 ^ s3, d5 ^ s2v);
        offset += 48;
        i -= 48;
      }
      seed = s0v ^ s1v ^ s2v;
    }
    while (i > 16) {
      uint64_t d0 = tc_wy_read_u64(bytes, offset);
      uint64_t d1 = tc_wy_read_u64(bytes, offset + 8);
      seed = tc_wy_mix(d0 ^ s1, d1 ^ seed);
      offset += 16;
      i -= 16;
    }
    a = tc_wy_read_u64(bytes, offset + i - 16);
    b = tc_wy_read_u64(bytes, offset + i - 8);
  }

  return tc_wy_mix(s1 ^ (uint64_t)len, tc_wy_mix(a ^ s1, b ^ seed));
}

// Per-file line/col lookup tables for FileOffset-mode Location
// reconstruction — the C VM's own copy of runtime.c's w_loc_register_file
// / w_loc_line_for_offset / w_loc_col_for_offset. Not shared with the
// compiled-binary runtime (this is a separate standalone process, so
// there's nothing to share across the process boundary anyway); each
// engine just needs its own consistent registry for its own compile run.
// TcValue is WValue (tc.h), so the array/string access below matches
// runtime.c's shape exactly — see that file's comment on why a
// Tungsten-level global was unreliable for this state in the first place.
typedef struct {
  char *path;
  int32_t *line_at;
  int32_t *col_at;
  uint32_t len;
} TcLocFileTable;

static TcLocFileTable *g_tc_loc_files = NULL;
static uint32_t g_tc_loc_file_count = 0;
static uint32_t g_tc_loc_file_cap = 0;

static int tc_loc_register_file(TcValue path, TcValue line_at_arr, TcValue col_at_arr) {
  char buf[6];
  size_t len;
  const char *s = tc_str_bytes(path, buf, &len);
  TcRuntimeArray *line_a = tc_as_array(line_at_arr);
  TcRuntimeArray *col_a = tc_as_array(col_at_arr);
  uint32_t n = (uint32_t)line_a->size;
  for (uint32_t i = 0; i < g_tc_loc_file_count; i++) {
    size_t plen = strlen(g_tc_loc_files[i].path);
    if (plen == len && memcmp(g_tc_loc_files[i].path, s, len) == 0 &&
        g_tc_loc_files[i].len == n) {
      int same = 1;
      for (uint32_t j = 0; j < n; j++) {
        int32_t line = (int32_t)tc_as_int(line_a->slots[line_a->start + j]);
        int32_t col = (int32_t)tc_as_int(col_a->slots[col_a->start + j]);
        if (g_tc_loc_files[i].line_at[j] != line || g_tc_loc_files[i].col_at[j] != col) {
          same = 0;
          break;
        }
      }
      if (same) return (int)(i + 1);
    }
  }
  if (g_tc_loc_file_count == g_tc_loc_file_cap) {
    g_tc_loc_file_cap = g_tc_loc_file_cap == 0 ? 8 : g_tc_loc_file_cap * 2;
    g_tc_loc_files = realloc(g_tc_loc_files, g_tc_loc_file_cap * sizeof(TcLocFileTable));
  }
  int32_t *line_buf = malloc(sizeof(int32_t) * (n > 0 ? n : 1));
  int32_t *col_buf = malloc(sizeof(int32_t) * (n > 0 ? n : 1));
  for (uint32_t i = 0; i < n; i++) {
    line_buf[i] = (int32_t)tc_as_int(line_a->slots[line_a->start + i]);
    col_buf[i] = (int32_t)tc_as_int(col_a->slots[col_a->start + i]);
  }
  char *path_copy = malloc(len + 1);
  memcpy(path_copy, s, len);
  path_copy[len] = '\0';
  g_tc_loc_files[g_tc_loc_file_count].path = path_copy;
  g_tc_loc_files[g_tc_loc_file_count].line_at = line_buf;
  g_tc_loc_files[g_tc_loc_file_count].col_at = col_buf;
  g_tc_loc_files[g_tc_loc_file_count].len = n;
  g_tc_loc_file_count++;
  return (int)g_tc_loc_file_count;
}

// Register a fast-parsed source's per-codepoint line/col tables directly
// (no TcValue arrays) — the C-side twin of tc_loc_register_file, sharing
// its registry and exact-layout dedupe (matching runtime.c:w_loc_register_file
// so two sources under one path never alias a shorter one's table).
int tc_vm_loc_register_source(const char *path, const TcSource *source) {
  size_t len = strlen(path);
  uint32_t n = (uint32_t)source->cp_count + 1; /* mirror build_line_index's trailing entry */
  for (uint32_t i = 0; i < g_tc_loc_file_count; i++) {
    size_t plen = strlen(g_tc_loc_files[i].path);
    if (plen == len && memcmp(g_tc_loc_files[i].path, path, len) == 0 &&
        g_tc_loc_files[i].len == n) {
      int same = 1;
      for (uint32_t j = 0; j < n; j++) {
        uint32_t byte = source->byte_offsets[j];
        int32_t line = (int32_t)source->byte_lines[byte];
        int32_t col = (int32_t)source->cp_cols[j];
        if (g_tc_loc_files[i].line_at[j] != line || g_tc_loc_files[i].col_at[j] != col) {
          same = 0;
          break;
        }
      }
      if (same) return (int)(i + 1);
    }
  }
  if (g_tc_loc_file_count == g_tc_loc_file_cap) {
    g_tc_loc_file_cap = g_tc_loc_file_cap == 0 ? 8 : g_tc_loc_file_cap * 2;
    g_tc_loc_files = realloc(g_tc_loc_files, g_tc_loc_file_cap * sizeof(TcLocFileTable));
  }
  int32_t *line_buf = malloc(sizeof(int32_t) * n);
  int32_t *col_buf = malloc(sizeof(int32_t) * n);
  if (!line_buf || !col_buf) {
    free(line_buf);
    free(col_buf);
    return 0;
  }
  for (uint32_t i = 0; i < n; i++) {
    uint32_t byte = source->byte_offsets[i];
    line_buf[i] = (int32_t)source->byte_lines[byte];
    col_buf[i] = (int32_t)source->cp_cols[i];
  }
  char *path_copy = malloc(len + 1);
  if (!path_copy) {
    free(line_buf);
    free(col_buf);
    return 0;
  }
  memcpy(path_copy, path, len);
  path_copy[len] = '\0';
  g_tc_loc_files[g_tc_loc_file_count].path = path_copy;
  g_tc_loc_files[g_tc_loc_file_count].line_at = line_buf;
  g_tc_loc_files[g_tc_loc_file_count].col_at = col_buf;
  g_tc_loc_files[g_tc_loc_file_count].len = n;
  g_tc_loc_file_count++;
  return (int)g_tc_loc_file_count;
}

static int tc_loc_line_for_offset(int file_id, int offset) {
  if (file_id < 1 || (uint32_t)file_id > g_tc_loc_file_count) return -1;
  TcLocFileTable *t = &g_tc_loc_files[file_id - 1];
  if (offset < 0 || (uint32_t)offset >= t->len) return -1;
  return t->line_at[offset];
}

static const char *tc_loc_path(int file_id) {
  if (file_id < 1 || (uint32_t)file_id > g_tc_loc_file_count) return NULL;
  return g_tc_loc_files[file_id - 1].path;
}

static int tc_loc_col_for_offset(int file_id, int offset) {
  if (file_id < 1 || (uint32_t)file_id > g_tc_loc_file_count) return -1;
  TcLocFileTable *t = &g_tc_loc_files[file_id - 1];
  if (offset < 0 || (uint32_t)offset >= t->len) return -1;
  return t->col_at[offset];
}

static int wyhash64_hex_string_value(TcValue text, TcValue *out, TcError *err) {
  if (tc_kind(text) != TC_VAL_STRING && tc_kind(text) != TC_VAL_SYMBOL) {
    tc_error_set(err, "wyhash64_hex_string expects string");
    return 0;
  }
  uint64_t hash = tc_wyhash64_bytes((const unsigned char *)tc_str_bytes_only(text), tc_str_len(text));
  char hex[17];
  static const char digits[] = "0123456789abcdef";
  for (int i = 15; i >= 0; i--) {
    hex[i] = digits[hash & 0xFULL];
    hash >>= 4;
  }
  hex[16] = '\0';
  return make_string_value(hex, 16, out, err);
}

static size_t utf8_sequence_len(const char *bytes, size_t len, size_t at) {
  if (at >= len) return 0;
  unsigned char b = (unsigned char)bytes[at];
  if (b < 0x80) return 1;
  if ((b & 0xE0) == 0xC0 && at + 1 < len) return 2;
  if ((b & 0xF0) == 0xE0 && at + 2 < len) return 3;
  if ((b & 0xF8) == 0xF0 && at + 3 < len) return 4;
  return 1;
}

static int64_t utf8_first_codepoint(const char *bytes, size_t len) {
  if (len == 0) return 0;
  unsigned char b0 = (unsigned char)bytes[0];
  if (b0 < 0x80) return b0;
  if ((b0 & 0xE0) == 0xC0 && len >= 2) {
    return ((int64_t)(b0 & 0x1F) << 6) | ((int64_t)((unsigned char)bytes[1] & 0x3F));
  }
  if ((b0 & 0xF0) == 0xE0 && len >= 3) {
    return ((int64_t)(b0 & 0x0F) << 12) |
           ((int64_t)((unsigned char)bytes[1] & 0x3F) << 6) |
           (int64_t)((unsigned char)bytes[2] & 0x3F);
  }
  if ((b0 & 0xF8) == 0xF0 && len >= 4) {
    return ((int64_t)(b0 & 0x07) << 18) |
           ((int64_t)((unsigned char)bytes[1] & 0x3F) << 12) |
           ((int64_t)((unsigned char)bytes[2] & 0x3F) << 6) |
           (int64_t)((unsigned char)bytes[3] & 0x3F);
  }
  return b0;
}

static int make_codepoint_string_value(int64_t cp, TcValue *out, TcError *err) {
  char buf[5];
  size_t len = 0;
  if (cp < 0x80) {
    buf[0] = (char)cp;
    len = 1;
  } else if (cp < 0x800) {
    buf[0] = (char)(0xC0 | (cp >> 6));
    buf[1] = (char)(0x80 | (cp & 0x3F));
    len = 2;
  } else if (cp < 0x10000) {
    buf[0] = (char)(0xE0 | (cp >> 12));
    buf[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
    buf[2] = (char)(0x80 | (cp & 0x3F));
    len = 3;
  } else {
    buf[0] = (char)(0xF0 | (cp >> 18));
    buf[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    buf[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    buf[3] = (char)(0x80 | (cp & 0x3F));
    len = 4;
  }
  return make_string_value(buf, len, out, err);
}

static unsigned char *lex64_flags_cache = NULL;
static size_t lex64_flags_cache_len = 0;

static int ensure_lex64_flags(TcError *err) {
  if (lex64_flags_cache) return 1;
  const char *table_path = getenv("TUNGSTEN_LEX64_TABLE");
  if (!table_path) table_path = "languages/tungsten/tungsten.lex64";
  lex64_flags_cache = tc_load_lex64_table(table_path, &lex64_flags_cache_len, err);
  return lex64_flags_cache != NULL;
}

static int string_lchs_value(TcValue receiver, int use_lang, TcValue *out, TcError *err) {
  if (use_lang && !ensure_lex64_flags(err)) return 0;
  size_t char_count = 0;
  for (size_t i = 0; i < tc_str_len(receiver);) {
    i += utf8_sequence_len(tc_str_bytes_only(receiver), tc_str_len(receiver), i);
    char_count++;
  }

  TcRuntimeArray *array = runtime_array_new(char_count, err);
  if (!array) return 0;

  size_t out_i = 0;
  for (size_t i = 0; i < tc_str_len(receiver);) {
    size_t byte_start = i;
    size_t clen = utf8_sequence_len(tc_str_bytes_only(receiver), tc_str_len(receiver), i);
    uint32_t cp = (uint32_t)utf8_first_codepoint(tc_str_bytes_only(receiver) + byte_start, clen);
    // Match runtime/runtime.c:
    //   .lchs() (no arg):     w_lexchar_cached(cp) | (cp << 18) — preserves
    //                         digit_value (bits 7-10) and other metadata.
    //   .lchs(lang) with arg: w_lexchar_lang() — replaces lower 11 bits with
    //                         the language's flag byte, wiping digit_value.
    uint64_t cached = w_lexchar_cached(cp);
    uint64_t lc = cached | (((uint64_t)cp & 0x1FFFFFULL) << 18);
    if (use_lang) {
      unsigned char flags = cp < lex64_flags_cache_len ? lex64_flags_cache[cp] : 0;
      lc = (lc & ~0x7FFULL) | (uint64_t)flags;
    }
    (void)clen;
    array->slots[out_i++] = int_value((int64_t)lc);
    i += clen;
  }

  *out = tc_box_array(array);
  return 1;
}

static int copy_string_bytes(const char *bytes, size_t len, char **out, size_t *len_out, TcError *err) {
  char *copy = (char *)malloc(len + 1);
  if (!copy) {
    tc_error_set(err, "string conversion allocation failed");
    return 0;
  }
  if (len > 0) memcpy(copy, bytes, len);
  copy[len] = '\0';
  *out = copy;
  *len_out = len;
  return 1;
}

static int value_to_string_copy(TcValue value, char **out, size_t *len_out, TcError *err);

/* Recursive container rendering for to_s — matches native w_to_s's
 * `[a, b]` / `{k: v, ...}` shapes (bare strings, insertion order). Depth
 * is capped at 8: beyond it (including reference cycles, which present as
 * unbounded depth) rendering falls back to the old count placeholder so
 * conversion always terminates. */
static int container_placeholder(TcValue value, char **out, size_t *len_out, TcError *err) {
  char buf[64];
  int len;
  if (tc_kind(value) == TC_VAL_ARRAY) {
    size_t n = tc_as_array(value) ? (size_t)tc_as_array(value)->size : 0;
    len = snprintf(buf, sizeof(buf), "[%zu item%s]", n, n == 1 ? "" : "s");
  } else {
    size_t n = tc_as_hash(value) ? (size_t)tc_as_hash(value)->count : 0;
    len = snprintf(buf, sizeof(buf), "{%zu pair%s}", n, n == 1 ? "" : "s");
  }
  if (len < 0) {
    tc_error_set(err, "container string conversion failed");
    return 0;
  }
  return copy_string_bytes(buf, (size_t)len, out, len_out, err);
}

static int sb_append(char **buf, size_t *len, size_t *cap, const char *s,
                     size_t n, TcError *err) {
  if (*len + n + 1 > *cap) {
    size_t nc = *cap * 2 + n + 16;
    char *nb = (char *)realloc(*buf, nc);
    if (!nb) {
      tc_error_set(err, "container string append failed");
      return 0;
    }
    *buf = nb;
    *cap = nc;
  }
  memcpy(*buf + *len, s, n);
  *len += n;
  (*buf)[*len] = '\0';
  return 1;
}

static int container_element_to_string(TcValue v, int depth, char **out,
                                       size_t *len_out, TcError *err);

static int container_to_string_copy(TcValue value, int depth, char **out,
                                    size_t *len_out, TcError *err) {
  if (depth >= 8) return container_placeholder(value, out, len_out, err);
  size_t cap = 64, len = 0;
  char *buf = (char *)malloc(cap);
  if (!buf) {
    tc_error_set(err, "container string alloc failed");
    return 0;
  }
  buf[0] = '\0';
  int ok = 1;
  if (tc_kind(value) == TC_VAL_ARRAY) {
    TcRuntimeArray *arr = tc_as_array(value);
    ok = sb_append(&buf, &len, &cap, "[", 1, err);
    for (int32_t i = 0; ok && arr && i < arr->size; i++) {
      if (i > 0) ok = sb_append(&buf, &len, &cap, ", ", 2, err);
      char *es = NULL;
      size_t el = 0;
      if (ok) ok = container_element_to_string(arr->slots[i], depth + 1, &es, &el, err);
      if (ok) ok = sb_append(&buf, &len, &cap, es, el, err);
      free(es);
    }
    if (ok) ok = sb_append(&buf, &len, &cap, "]", 1, err);
  } else {
    TcRuntimeHash *h = tc_as_hash(value);
    ok = sb_append(&buf, &len, &cap, "{", 1, err);
    int first = 1;
    for (uint32_t i = 0; ok && h && i < h->used; i++) {
      if (h->keys[i] == TC_HASH_TOMBSTONE) continue;
      if (!first) ok = sb_append(&buf, &len, &cap, ", ", 2, err);
      first = 0;
      char *ks = NULL;
      size_t kl = 0;
      if (ok) ok = container_element_to_string(h->keys[i], depth + 1, &ks, &kl, err);
      if (ok) ok = sb_append(&buf, &len, &cap, ks, kl, err);
      free(ks);
      if (ok) ok = sb_append(&buf, &len, &cap, ": ", 2, err);
      char *vs = NULL;
      size_t vl = 0;
      if (ok) ok = container_element_to_string(h->values[i], depth + 1, &vs, &vl, err);
      if (ok) ok = sb_append(&buf, &len, &cap, vs, vl, err);
      free(vs);
    }
    if (ok) ok = sb_append(&buf, &len, &cap, "}", 1, err);
  }
  if (!ok) {
    free(buf);
    return 0;
  }
  *out = buf;
  *len_out = len;
  return 1;
}

static int container_element_to_string(TcValue v, int depth, char **out,
                                       size_t *len_out, TcError *err) {
  if (tc_kind(v) == TC_VAL_ARRAY || tc_kind(v) == TC_VAL_HASH)
    return container_to_string_copy(v, depth, out, len_out, err);
  return value_to_string_copy(v, out, len_out, err);
}

static int value_to_string_copy(TcValue value, char **out, size_t *len_out, TcError *err) {
  if (tc_kind(value) == TC_VAL_STRING || tc_kind(value) == TC_VAL_SYMBOL) {
    return copy_string_bytes(tc_str_bytes_only(value), tc_str_len(value), out, len_out, err);
  }
  if (tc_kind(value) == TC_VAL_NIL || (tc_kind(value) == TC_VAL_WVALUE && tc_as_wvalue(value) == W_NIL)) {
    // Match runtime/runtime.c:w_to_s — nil.to_s() returns "" in the
    // native compiler, not "nil". The C VM previously returned "nil"
    // (more debug-friendly) but that diverged from native and caused
    // the bootstrap's compile to produce different IR under the C VM
    // vs stage 2. Specifically, error-formatter strings like
    //   "expected [foo], got [bar]"
    // where bar can be nil — under the C VM the produced binary's
    // string had "nil" interpolated; native got "". Same divergence
    // surfaces in compiler-internal type-inference when string-
    // concatenated probe values are inserted into hashes keyed by
    // their string form.
    return copy_string_bytes("", 0, out, len_out, err);
  }
  if (tc_kind(value) == TC_VAL_WVALUE && tc_as_wvalue(value) == W_TRUE) {
    return copy_string_bytes("true", 4, out, len_out, err);
  }
  if (tc_kind(value) == TC_VAL_WVALUE && tc_as_wvalue(value) == W_FALSE) {
    return copy_string_bytes("false", 5, out, len_out, err);
  }
  if (value_is_int(value)) {
    char buf[64];
    int len = snprintf(buf, sizeof(buf), "%lld", (long long)value_as_int(value));
    if (len < 0) {
      tc_error_set(err, "integer string conversion failed");
      return 0;
    }
    return copy_string_bytes(buf, (size_t)len, out, len_out, err);
  }
  if (tc_kind(value) == TC_VAL_ARRAY) {
    return container_to_string_copy(value, 0, out, len_out, err);
  }
  if (tc_kind(value) == TC_VAL_HASH) {
    return container_to_string_copy(value, 0, out, len_out, err);
  }
  if (tc_kind(value) == TC_VAL_OBJECT) {
    if (!tc_as_object(value)) return copy_string_bytes("#<nil-object>", 13, out, len_out, err);
    if (object_is_class(tc_as_object(value), "StringBuffer", 12)) {
      return copy_string_bytes(tc_as_object(value)->buffer ? tc_as_object(value)->buffer : "",
                               tc_as_object(value)->buffer_len, out, len_out, err);
    }
    size_t len = tc_as_object(value)->class_name_len + 3;
    char *buf = (char *)malloc(len + 1);
    if (!buf) {
      tc_error_set(err, "object string conversion allocation failed");
      return 0;
    }
    memcpy(buf, "#<", 2);
    memcpy(buf + 2, tc_as_object(value)->class_name, tc_as_object(value)->class_name_len);
    buf[len - 1] = '>';
    buf[len] = '\0';
    *out = buf;
    *len_out = len;
    return 1;
  }
  if (tc_kind(value) == TC_VAL_AST) {
    if (tc_as_ast_ptr(&value)->kind == TC_AST_STRING || tc_as_ast_ptr(&value)->kind == TC_AST_SYMBOL) {
      return copy_string_bytes(tc_as_ast_ptr(&value)->as.string.bytes, tc_as_ast_ptr(&value)->as.string.len, out, len_out, err);
    }
    return copy_string_bytes("[ast]", 5, out, len_out, err);
  }
  tc_error_set(err, "unsupported string conversion");
  return 0;
}

static int concat_values(TcValue a, TcValue b, TcValue *out, TcError *err) {
  // Fast path: both operands already carry directly-readable bytes
  // (string, symbol). Skip the two value_to_string_copy temp allocations
  // and write straight into the result buffer.
  TcValueKind ka = tc_kind(a), kb = tc_kind(b);
  int a_direct = (ka == TC_VAL_STRING || ka == TC_VAL_SYMBOL);
  int b_direct = (kb == TC_VAL_STRING || kb == TC_VAL_SYMBOL);
  if (a_direct && b_direct) {
    size_t la = tc_str_len(a), lb = tc_str_len(b);
    if (la == 0 && kb == TC_VAL_STRING) { *out = b; return 1; }
    if (lb == 0 && ka == TC_VAL_STRING) { *out = a; return 1; }
    if (la + lb <= 1) {
      const char *src = la ? tc_str_bytes_only(a) : (lb ? tc_str_bytes_only(b) : "");
      return make_string_value(src, la + lb, out, err);
    }
    char *joined = heap_string_alloc(la + lb, err);
    if (!joined) return 0;
    if (la > 0) memcpy(joined, tc_str_bytes_only(a), la);
    if (lb > 0) memcpy(joined + la, tc_str_bytes_only(b), lb);
    *out = tc_box_string_bytes(joined, la + lb, 1);
    return 1;
  }
  char *left = NULL;
  char *right = NULL;
  size_t left_len = 0;
  size_t right_len = 0;
  if (!value_to_string_copy(a, &left, &left_len, err) ||
      !value_to_string_copy(b, &right, &right_len, err)) {
    free(left);
    free(right);
    return 0;
  }
  char *joined = heap_string_alloc(left_len + right_len, err);
  if (!joined) {
    free(left);
    free(right);
    return 0;
  }
  memcpy(joined, left, left_len);
  memcpy(joined + left_len, right, right_len);
  free(left);
  free(right);
  *out = tc_box_string_bytes(joined, left_len + right_len, 1);
  return 1;
}

static int string_replace_all(TcValue receiver, TcValue needle, TcValue replacement, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING || tc_kind(needle) != TC_VAL_STRING || tc_kind(replacement) != TC_VAL_STRING) {
    tc_error_set(err, "replace expects string receiver and arguments");
    return 0;
  }
  if (tc_str_len(needle) == 0) return make_string_value(tc_str_bytes_only(receiver), tc_str_len(receiver), out, err);
  size_t count = 0;
  for (size_t i = 0; i + tc_str_len(needle) <= tc_str_len(receiver);) {
    if (memcmp(tc_str_bytes_only(receiver) + i, tc_str_bytes_only(needle), tc_str_len(needle)) == 0) {
      count++;
      i += tc_str_len(needle);
    } else {
      i++;
    }
  }
  size_t len = tc_str_len(receiver) + count * (tc_str_len(replacement) - tc_str_len(needle));
  char *buf = heap_string_alloc(len, err);
  if (!buf) return 0;
  size_t src = 0;
  size_t dst = 0;
  while (src < tc_str_len(receiver)) {
    if (src + tc_str_len(needle) <= tc_str_len(receiver) && memcmp(tc_str_bytes_only(receiver) + src, tc_str_bytes_only(needle), tc_str_len(needle)) == 0) {
      memcpy(buf + dst, tc_str_bytes_only(replacement), tc_str_len(replacement));
      dst += tc_str_len(replacement);
      src += tc_str_len(needle);
    } else {
      buf[dst++] = tc_str_bytes_only(receiver)[src++];
    }
  }
  *out = tc_box_string_bytes(buf, dst, 1);
  return 1;
}

static int string_index_value(TcValue receiver, TcValue needle, TcValue offset_value,
                              int has_offset, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING || tc_kind(needle) != TC_VAL_STRING) {
    tc_error_set(err, "index expects string receiver and argument");
    return 0;
  }
  size_t offset = 0;
  if (has_offset) {
    if (!value_is_int(offset_value)) {
      tc_error_set(err, "index offset must be an integer");
      return 0;
    }
    int64_t requested = value_as_int(offset_value);
    if (requested < 0 || (size_t)requested > tc_str_len(receiver)) {
      *out = tc_box_nil();
      return 1;
    }
    offset = (size_t)requested;
  }
  if (tc_str_len(needle) == 0) {
    *out = int_value((int64_t)offset);
    return 1;
  }
  for (size_t i = offset; i + tc_str_len(needle) <= tc_str_len(receiver); i++) {
    if (memcmp(tc_str_bytes_only(receiver) + i, tc_str_bytes_only(needle), tc_str_len(needle)) == 0) {
      *out = int_value((int64_t)i);
      return 1;
    }
  }
  *out = tc_box_nil();
  return 1;
}

static int string_rindex_value(TcValue receiver, TcValue needle, TcValue pos_value,
                               int has_pos, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING || tc_kind(needle) != TC_VAL_STRING) {
    tc_error_set(err, "rindex expects string receiver and argument");
    return 0;
  }
  size_t limit = tc_str_len(receiver);
  if (has_pos) {
    if (!value_is_int(pos_value)) {
      tc_error_set(err, "rindex position must be an integer");
      return 0;
    }
    int64_t requested = value_as_int(pos_value);
    if (requested < 0) {
      *out = tc_box_nil();
      return 1;
    }
    if ((size_t)requested < limit) limit = (size_t)requested;
  }
  if (tc_str_len(needle) == 0) {
    *out = int_value((int64_t)limit);
    return 1;
  }
  if (tc_str_len(needle) <= tc_str_len(receiver)) {
    size_t start = tc_str_len(receiver) - tc_str_len(needle);
    if (limit < start) start = limit;
    for (size_t i = start + 1; i-- > 0; ) {
      if (memcmp(tc_str_bytes_only(receiver) + i, tc_str_bytes_only(needle), tc_str_len(needle)) == 0) {
        *out = int_value((int64_t)i);
        return 1;
      }
    }
  }
  *out = tc_box_nil();
  return 1;
}

static int64_t tc_stat_mtime_ns(const struct stat *st) {
#ifdef __APPLE__
  return (int64_t)st->st_mtimespec.tv_sec * 1000000000LL +
         (int64_t)st->st_mtimespec.tv_nsec;
#elif defined(__linux__)
  return (int64_t)st->st_mtim.tv_sec * 1000000000LL +
         (int64_t)st->st_mtim.tv_nsec;
#else
  return (int64_t)st->st_mtime * 1000000000LL;
#endif
}

static int64_t tc_stat_atime_ns(const struct stat *st) {
#ifdef __APPLE__
  return (int64_t)st->st_atimespec.tv_sec * 1000000000LL +
         (int64_t)st->st_atimespec.tv_nsec;
#elif defined(__linux__)
  return (int64_t)st->st_atim.tv_sec * 1000000000LL +
         (int64_t)st->st_atim.tv_nsec;
#else
  return (int64_t)st->st_atime * 1000000000LL;
#endif
}

static int64_t tc_stat_ctime_ns(const struct stat *st) {
#ifdef __APPLE__
  return (int64_t)st->st_ctimespec.tv_sec * 1000000000LL +
         (int64_t)st->st_ctimespec.tv_nsec;
#elif defined(__linux__)
  return (int64_t)st->st_ctim.tv_sec * 1000000000LL +
         (int64_t)st->st_ctim.tv_nsec;
#else
  return (int64_t)st->st_ctime * 1000000000LL;
#endif
}

static const char *tc_stat_type_name(mode_t mode) {
  if (S_ISREG(mode)) return "file";
  if (S_ISDIR(mode)) return "directory";
  if (S_ISLNK(mode)) return "symlink";
  if (S_ISCHR(mode)) return "character";
  if (S_ISBLK(mode)) return "block";
  if (S_ISFIFO(mode)) return "fifo";
#ifdef S_ISSOCK
  if (S_ISSOCK(mode)) return "socket";
#endif
  return "unknown";
}

static int stat_path_value(TcValue path_value, int follow, struct stat *st,
                           TcError *err) {
  if (tc_kind(path_value) != TC_VAL_STRING && tc_kind(path_value) != TC_VAL_SYMBOL) {
    tc_error_set(err, "file metadata path must be a string");
    return -1;
  }
  size_t len = tc_str_len(path_value);
  char *path = (char *)malloc(len + 1);
  if (!path) {
    tc_error_set(err, "file metadata path allocation failed");
    return -1;
  }
  memcpy(path, tc_str_bytes_only(path_value), len);
  path[len] = '\0';
  int rc = follow ? stat(path, st) : lstat(path, st);
  free(path);
  return rc == 0 ? 1 : 0;
}

static int file_mtime_ns_value(TcValue path_value, TcValue *out, TcError *err) {
  struct stat st;
  int found = stat_path_value(path_value, 1, &st, err);
  if (found < 0) return 0;
  *out = found ? int_value(tc_stat_mtime_ns(&st)) : tc_box_nil();
  return 1;
}

static int file_stat_data_value(TcValue path_value, TcValue follow_value,
                                TcValue *out, TcError *err) {
  struct stat st;
  int found = stat_path_value(path_value, !falsey(follow_value), &st, err);
  if (found < 0) return 0;
  if (!found) {
    *out = tc_box_nil();
    return 1;
  }
  TcRuntimeArray *data = runtime_array_new(15, err);
  if (!data) return 0;
  data->slots[0] = int_value((int64_t)st.st_dev);
  data->slots[1] = int_value((int64_t)st.st_ino);
  data->slots[2] = int_value((int64_t)st.st_mode);
  data->slots[3] = int_value((int64_t)st.st_nlink);
  data->slots[4] = int_value((int64_t)st.st_uid);
  data->slots[5] = int_value((int64_t)st.st_gid);
  data->slots[6] = int_value((int64_t)st.st_rdev);
  data->slots[7] = int_value((int64_t)st.st_size);
  data->slots[8] = int_value((int64_t)st.st_blksize);
  data->slots[9] = int_value((int64_t)st.st_blocks);
  data->slots[10] = int_value(tc_stat_atime_ns(&st));
  data->slots[11] = int_value(tc_stat_mtime_ns(&st));
  data->slots[12] = int_value(tc_stat_ctime_ns(&st));
#ifdef __APPLE__
  data->slots[13] = int_value((int64_t)st.st_birthtimespec.tv_sec * 1000000000LL +
                              (int64_t)st.st_birthtimespec.tv_nsec);
#else
  data->slots[13] = tc_box_nil();
#endif
  const char *type_name = tc_stat_type_name(st.st_mode);
  if (!make_string_value(type_name, strlen(type_name), &data->slots[14], err)) {
    free(data->slots);
    free(data);
    return 0;
  }
  *out = tc_box_array(data);
  return 1;
}

static int digest_file64_value(TcValue path_value, TcValue *out, TcError *err) {
  if (tc_kind(path_value) != TC_VAL_STRING && tc_kind(path_value) != TC_VAL_SYMBOL) {
    tc_error_set(err, "digest_file64 path must be a string");
    return 0;
  }
  size_t path_len = tc_str_len(path_value);
  char *path = (char *)malloc(path_len + 1);
  if (!path) {
    tc_error_set(err, "digest_file64 path allocation failed");
    return 0;
  }
  memcpy(path, tc_str_bytes_only(path_value), path_len);
  path[path_len] = '\0';
  FILE *file = fopen(path, "rb");
  free(path);
  if (!file) {
    *out = tc_box_nil();
    return 1;
  }
  if (fseek(file, 0, SEEK_END) != 0) {
    fclose(file);
    *out = tc_box_nil();
    return 1;
  }
  long end = ftell(file);
  if (end < 0 || fseek(file, 0, SEEK_SET) != 0) {
    fclose(file);
    *out = tc_box_nil();
    return 1;
  }
  size_t len = (size_t)end;
  unsigned char *bytes = (unsigned char *)malloc(len > 0 ? len : 1);
  if (!bytes) {
    fclose(file);
    tc_error_set(err, "digest_file64 buffer allocation failed");
    return 0;
  }
  size_t read_len = fread(bytes, 1, len, file);
  int failed = ferror(file);
  fclose(file);
  if (failed || read_len != len) {
    free(bytes);
    *out = tc_box_nil();
    return 1;
  }
  uint64_t digest = tc_wyhash64_bytes(bytes, len);
  free(bytes);
  *out = int_value((int64_t)digest);
  return 1;
}

static int string_slice_value(TcValue receiver, TcValue start_value, TcValue len_value, int has_len,
                              TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING || !value_is_int(start_value)) {
    tc_error_set(err, "slice expects string receiver and integer start");
    return 0;
  }
  int64_t start = value_as_int(start_value);
  int64_t len = has_len ? (value_is_int(len_value) ? value_as_int(len_value) : -1) : 1;
  if (start < 0) start += (int64_t)tc_str_len(receiver);
  if (start < 0 || start > (int64_t)tc_str_len(receiver) || len < 0) {
    *out = tc_box_nil();
    return 1;
  }
  if (start + len > (int64_t)tc_str_len(receiver)) len = (int64_t)tc_str_len(receiver) - start;
  if (start == 0 && (size_t)len == tc_str_len(receiver)) {
    *out = receiver;
    return 1;
  }
  return make_string_value(tc_str_bytes_only(receiver) + start, (size_t)len, out, err);
}

static int string_strip_value(TcValue receiver, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING) {
    tc_error_set(err, "strip expects string receiver");
    return 0;
  }
  size_t start = 0;
  size_t end = tc_str_len(receiver);
  while (start < end && isspace((unsigned char)tc_str_bytes_only(receiver)[start])) start++;
  while (end > start && isspace((unsigned char)tc_str_bytes_only(receiver)[end - 1])) end--;
  if (start == 0 && end == tc_str_len(receiver)) {
    *out = receiver;
    return 1;
  }
  return make_string_value(tc_str_bytes_only(receiver) + start, end - start, out, err);
}

static int string_case_value(TcValue receiver, int upper, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING) {
    tc_error_set(err, "case conversion expects string receiver");
    return 0;
  }
  char *buf = heap_string_alloc(tc_str_len(receiver), err);
  if (!buf) return 0;
  for (size_t i = 0; i < tc_str_len(receiver); i++) {
    unsigned char c = (unsigned char)tc_str_bytes_only(receiver)[i];
    buf[i] = (char)(upper ? toupper(c) : tolower(c));
  }
  *out = tc_box_string_bytes(buf, tc_str_len(receiver), 1);
  return 1;
}

static TcRuntimeArray *runtime_array_new(size_t count, TcError *err) {
  TcRuntimeArray *array = (TcRuntimeArray *)calloc(1, sizeof(TcRuntimeArray));
  if (!array) {
    tc_error_set(err, "array allocation failed");
    return NULL;
  }
  array->ebits = 65;  // polymorphic w64 tier (matches WArray default)
  array->size = (int32_t)count;
  array->cap = (int32_t)count;
  if (count > 0) {
    array->slots = (TcValue *)calloc(count, sizeof(TcValue));
    if (!array->slots) {
      free(array);
      tc_error_set(err, "array item allocation failed");
      return NULL;
    }
  }
  return array;
}

static int runtime_array_ensure_cap(TcRuntimeArray *array, size_t needed, TcError *err) {
  if ((size_t)array->cap >= needed) return 1;
  size_t cap = array->cap ? (size_t)array->cap * 2 : 8;
  while (cap < needed) cap *= 2;
  TcValue *slots = (TcValue *)realloc(array->slots, cap * sizeof(TcValue));
  if (!slots) {
    tc_error_set(err, "array growth failed");
    return 0;
  }
  array->slots = slots;
  array->cap = (int32_t)cap;
  return 1;
}

// Mirror runtime/runtime.c:w_hash_allocate_storage — ONE malloc block:
// [keys dense][values dense][index cap], keys is the base. Dense arrays
// hold 3/4 of cap (the load-factor ceiling guarantees `used` never
// reaches that before a rebuild); index memset to all-empty (-1).
static inline size_t hash_dense_cap(size_t cap) { return cap - cap / 4; }

static int hash_allocate_storage(TcRuntimeHash *hash, size_t cap, TcError *err) {
  size_t dense_cap = hash_dense_cap(cap);
  uint8_t *block = (uint8_t *)malloc(dense_cap * 2 * sizeof(WValue) +
                                     cap * sizeof(int32_t));
  if (!block) {
    tc_error_set(err, "hash entry allocation failed");
    return 0;
  }
  hash->cap = (uint32_t)cap;
  hash->count = 0;
  hash->used = 0;
  hash->keys = (WValue *)block;
  hash->values = (WValue *)(block + dense_cap * sizeof(WValue));
  hash->index = (int32_t *)(block + 2 * dense_cap * sizeof(WValue));
  memset(hash->index, 0xFF, cap * sizeof(int32_t));  // all TC_HASH_SLOT_EMPTY
  return 1;
}

// Capacity must be a power of two for `& (cap - 1)`-based slotting.
// Iteration order is insertion order on every engine, so the pre-size
// here is purely an allocation optimization — `hint` inserts complete
// without intermediate rebuilds.
static TcRuntimeHash *runtime_hash_new(size_t hint, TcError *err) {
  TcRuntimeHash *hash = (TcRuntimeHash *)calloc(1, sizeof(TcRuntimeHash));
  if (!hash) {
    tc_error_set(err, "hash allocation failed");
    return NULL;
  }
  size_t cap = 8;
  while (hint * 4 >= cap * 3) cap *= 2;
  if (!hash_allocate_storage(hash, cap, err)) {
    free(hash);
    return NULL;
  }
  return hash;
}

// Wyhash — bit-exact copy of runtime/runtime.c's w_hash_wyhash.
// Used for string/symbol bytes; with the same input both implementations
// produce the same 64-bit digest, so a key falls in the same slot in both.
static inline uint64_t wymix(uint64_t a, uint64_t b) {
  __uint128_t r = (__uint128_t)a * b;
  return (uint64_t)(r >> 64) ^ (uint64_t)r;
}

static uint64_t wyhash(const uint8_t *data, size_t len) {
  // s0 in the runtime — referenced in the comment, but unused on the
  // short-key fast path so dropped here to avoid -Wunused-variable.
  const uint64_t s1 = 0xe7037ed1a0b428dbULL;
  const uint64_t s2 = 0x8ebc6af09c88c6e3ULL;
  const uint64_t s3 = 0x589965cc75374cc3ULL;
  uint64_t seed = 0x1234567890abcdefULL;
  uint64_t a, b;

  if (len <= 16) {
    if (len >= 4) {
      size_t mid = (len >> 3) << 2;
      a = (tc_wy_read_u32(data, 0) << 32) | tc_wy_read_u32(data, mid);
      b = (tc_wy_read_u32(data, len - 4) << 32) | tc_wy_read_u32(data, len - 4 - mid);
    } else if (len > 0) {
      a = ((uint64_t)data[0] << 16) | ((uint64_t)data[len >> 1] << 8) | data[len - 1];
      b = 0;
    } else {
      a = b = 0;
    }
  } else {
    size_t i = len;
    if (i > 48) {
      uint64_t s0v = seed, s1v = seed, s2v = seed;
      do {
        uint64_t d0, d1, d2, d3, d4, d5;
        memcpy(&d0, data,      8); memcpy(&d1, data + 8,  8);
        memcpy(&d2, data + 16, 8); memcpy(&d3, data + 24, 8);
        memcpy(&d4, data + 32, 8); memcpy(&d5, data + 40, 8);
        s0v = wymix(d0 ^ s1, d1 ^ s0v);
        s1v = wymix(d2 ^ s2, d3 ^ s1v);
        s2v = wymix(d4 ^ s3, d5 ^ s2v);
        data += 48; i -= 48;
      } while (i > 48);
      seed = s0v ^ s1v ^ s2v;
    }
    while (i > 16) {
      uint64_t d0, d1;
      memcpy(&d0, data, 8); memcpy(&d1, data + 8, 8);
      seed = wymix(d0 ^ s1, d1 ^ seed);
      data += 16; i -= 16;
    }
    uint64_t d0, d1;
    memcpy(&d0, data + i - 16, 8); memcpy(&d1, data + i - 8, 8);
    a = d0; b = d1;
  }
  return wymix(s1 ^ len, wymix(a ^ s1, b ^ seed));
}

static inline uint64_t splitmix64(uint64_t v) {
  v ^= v >> 30; v *= 0xbf58476d1ce4e5b9ULL;
  v ^= v >> 27; v *= 0x94d049bb133111ebULL;
  v ^= v >> 31; return v;
}

// Match runtime/runtime.c:w_hash_value's per-kind dispatch:
//   strings: wyhash of the bytes
//   symbols: wyhash XOR 0x9e3779b97f4a7c15 (golden ratio)
//   everything else: splitmix64 of the bit pattern
// Stays kind-aligned with native so the same key lands in the same slot
// in both implementations — that's what makes hash iteration order match.
TC_ALWAYS_INLINE uint64_t hash_value64(TcValue value) {
  if (w_is_symbol(value)) {
    const char *bytes = tc_str_bytes_only(value);
    TcHeapString *hs = tc_heap_string_header(bytes);
    uint64_t h = hs->cached_hash;
    if (__builtin_expect(h != 0, 1)) return h;
    h = wyhash((const uint8_t *)bytes, hs->len) ^ 0x9e3779b97f4a7c15ULL;
    hs->cached_hash = h;
    return h;
  }
  if (w_is_string(value)) {
    const char *bytes = tc_str_bytes_only(value);
    TcHeapString *hs = tc_heap_string_header(bytes);
    uint64_t h = hs->cached_hash;
    if (__builtin_expect(h != 0, 1)) return h;
    h = wyhash((const uint8_t *)bytes, hs->len);
    hs->cached_hash = h;
    return h;
  }
  if (w_is_int(value)) {
    return splitmix64((uint64_t)w_as_int(value));
  }
  switch (tc_kind(value)) {
    case TC_VAL_AST:
      switch (tc_as_ast_ptr(&value)->kind) {
        case TC_AST_STRING:
          return wyhash((const uint8_t *)tc_as_ast_ptr(&value)->as.string.bytes,
                        tc_as_ast_ptr(&value)->as.string.len);
        case TC_AST_SYMBOL:
          return wyhash((const uint8_t *)tc_as_ast_ptr(&value)->as.string.bytes,
                        tc_as_ast_ptr(&value)->as.string.len) ^ 0x9e3779b97f4a7c15ULL;
        case TC_AST_INT:
          return splitmix64((uint64_t)tc_as_ast_ptr(&value)->as.integer);
        default:
          return splitmix64((uintptr_t)tc_as_ast_ptr(&value)->as.array);
      }
    case TC_VAL_INT:
      return splitmix64((uint64_t)tc_as_int(value));
    default:
      return splitmix64((uint64_t)value);
  }
}

// Probe the index table for `key`. Returns the index-table slot where the
// key lives or where an insert should land (first tombstone reused), and
// writes the dense offset to *dense_out on a hit (-1 on a miss). Returns
// -1 only for the degenerate all-tombstone table with no match. Mirrors
// runtime.c:w_hash_find_slot.
static int64_t hash_find_slot(TcRuntimeHash *hash, TcValue key, int64_t *dense_out) {
  size_t mask = hash->cap - 1;
  size_t idx = (size_t)hash_value64(key) & mask;
  int64_t first_tombstone = -1;
  for (size_t probes = 0; probes < hash->cap; probes++) {
    int32_t d = hash->index[idx];
    if (d == TC_HASH_SLOT_EMPTY) {
      *dense_out = -1;
      return first_tombstone >= 0 ? first_tombstone : (int64_t)idx;
    }
    if (d == TC_HASH_SLOT_TOMB) {
      if (first_tombstone < 0) first_tombstone = (int64_t)idx;
    } else {
      // Bit-equal short-circuit: interned symbols and inline ints compare
      // equal at the WValue bit level, so the hot probe shape (sym key,
      // sym slot) hits without entering the function. Live index slots
      // never reference a hole, so no sentinel checks on dense keys.
      TcValue k = hash->keys[d];
      if (k == key ||
          (!(w_is_symbol(k) && w_is_symbol(key)) && value_equal(k, key))) {
        *dense_out = (int64_t)d;
        return (int64_t)idx;
      }
    }
    idx = (idx + 1) & mask;
  }

  // A delete-heavy table may contain no empty slot. Terminate after one full
  // circuit and let insertion reuse the first tombstone instead of spinning.
  *dense_out = -1;
  return first_tombstone;
}

// Read-only probe: dense offset of key, or -1. Skips the insertion-slot
// bookkeeping hash_find_slot carries. Mirrors runtime.c:w_hash_probe.
TC_ALWAYS_INLINE int64_t hash_probe(TcRuntimeHash *hash, TcValue key) {
  size_t mask = hash->cap - 1;
  size_t idx = (size_t)hash_value64(key) & mask;
  for (size_t probes = 0; probes < hash->cap; probes++) {
    int32_t d = hash->index[idx];
    if (d == TC_HASH_SLOT_EMPTY) return -1;
    if (d != TC_HASH_SLOT_TOMB) {
      TcValue k = hash->keys[d];
      if (k == key ||
          (!(w_is_symbol(k) && w_is_symbol(key)) && value_equal(k, key)))
        return (int64_t)d;
    }
    idx = (idx + 1) & mask;
  }
  return -1;
}

// Compact the dense entries (dropping holes, preserving insertion order),
// then rebuild the index table at `min_cap` rounded up to a power of two
// >= 8. A cap change compacts straight into a fresh block; same-cap
// compacts in place. Mirrors runtime/runtime.c:w_hash_rebuild.
static int hash_grow(TcRuntimeHash *hash, size_t min_cap, TcError *err) {
  size_t cap = 8;
  while (cap < min_cap) cap *= 2;

  if (cap != hash->cap) {
    WValue *old_keys = hash->keys;
    WValue *old_values = hash->values;
    uint32_t old_used = hash->used;
    if (!hash_allocate_storage(hash, cap, err)) return 0;
    uint32_t w = 0;
    for (uint32_t i = 0; i < old_used; i++) {
      if (old_keys[i] == TC_HASH_TOMBSTONE) continue;
      hash->keys[w] = old_keys[i];
      hash->values[w] = old_values[i];
      w++;
    }
    hash->used = w;
    hash->count = w;
    free(old_keys);  // block base — frees old values/index too
  } else {
    uint32_t w = 0;
    for (uint32_t i = 0; i < hash->used; i++) {
      if (hash->keys[i] == TC_HASH_TOMBSTONE) continue;
      if (w != i) {
        hash->keys[w] = hash->keys[i];
        hash->values[w] = hash->values[i];
      }
      w++;
    }
    hash->used = w;
    hash->count = w;
    memset(hash->index, 0xFF, hash->cap * sizeof(int32_t));
  }

  // Keys are unique, so probing to the first empty slot is sufficient.
  size_t mask = hash->cap - 1;
  for (uint32_t d = 0; d < hash->used; d++) {
    size_t idx = (size_t)hash_value64(hash->keys[d]) & mask;
    while (hash->index[idx] != TC_HASH_SLOT_EMPTY) idx = (idx + 1) & mask;
    hash->index[idx] = (int32_t)d;
  }
  return 1;
}


// Forward declaration: ast_to_runtime is defined alongside ast_to_value
// (later in the file) but hash_set_value is the canonical store boundary
// where AST values must be promoted to mutable runtime equivalents.
static int ast_to_runtime(TcAstValue *ast, TcValue *out, TcError *err);

// Promote AST aggregates to runtime aggregates. The C VM stores parser
// output as TC_VAL_AST (arena-allocated, immutable). User code that puts
// AST nodes into a runtime hash/array and later mutates them via `[]=`
// would silently no-op, so convert at the store boundary.
TC_ALWAYS_INLINE int promote_ast_value(TcValue *value, TcError *err) {
  if (__builtin_expect(tc_kind(*value) != TC_VAL_AST, 1)) return 1;
  TcAstValue *ast = tc_as_ast_ptr(value);
  if (ast->kind != TC_AST_HASH && ast->kind != TC_AST_ARRAY) return 1;
  return ast_to_runtime(ast, value, err);
}

static int hash_set_value(TcRuntimeHash *hash, TcValue key, TcValue value, TcError *err) {
  if (hash->flags & TC_HASH_FLAG_FROZEN) {
    tc_error_set(err, "FrozenError: cannot modify frozen Hash");
    return 0;
  }
  if (!promote_ast_value(&value, err)) return 0;
  if (hash->cap == 0 && !hash_grow(hash, 8, err)) return 0;
  // Keep consumed dense entries (live + holes) below 75% of cap — that
  // bound is also what guarantees a free dense slot. Grow when live
  // entries need the room; otherwise rebuild at the same size to discard
  // holes and tombstones. Mirrors runtime/runtime.c:w_hash_prepare_set.
  if ((hash->used + 1) * 4 >= hash->cap * 3) {
    size_t min_cap =
        (hash->count + 1) * 4 >= hash->cap * 3 ? hash->cap * 2 : hash->cap;
    if (!hash_grow(hash, min_cap, err)) return 0;
  }
  int64_t dense = -1;
  int64_t slot = hash_find_slot(hash, key, &dense);
  if (slot < 0) {
    if (!hash_grow(hash, hash->cap * 2, err)) return 0;
    slot = hash_find_slot(hash, key, &dense);
    if (slot < 0) {
      tc_error_set(err, "hash insertion found no available slot");
      return 0;
    }
  }
  hash->flags &= ~(TC_HASH_FLAG_RANGE_CHECKED | TC_HASH_FLAG_IS_RANGE);
  if (key == SYM_NODE) {
    if (value != W_NIL) hash->flags |= TC_HASH_FLAG_HAS_NODE;
    else hash->flags &= ~TC_HASH_FLAG_HAS_NODE;
    if (w_is_symbol(value)) hash->flags |= TC_HASH_FLAG_IS_AST;
    else hash->flags &= ~TC_HASH_FLAG_IS_AST;
  }
  if (dense >= 0) {
    // Overwrite keeps the key's insertion position.
    hash->values[dense] = value;
    return 1;
  }
  uint32_t d = hash->used++;
  hash->keys[d] = key;
  hash->values[d] = value;
  hash->index[slot] = (int32_t)d;
  hash->count++;
  return 1;
}

TC_ALWAYS_INLINE TcValue hash_get_value(TcRuntimeHash *hash, TcValue key) {
  if (!hash || hash->cap == 0) return tc_box_nil();
  int64_t dense = hash_probe(hash, key);
  return dense >= 0 ? hash->values[dense] : tc_box_nil();
}

static TcValue hash_delete_value(TcRuntimeHash *hash, TcValue key) {
  if (!hash || hash->cap == 0) return tc_box_nil();
  int64_t dense = -1;
  int64_t slot = hash_find_slot(hash, key, &dense);
  if (dense < 0) return tc_box_nil();
  hash->flags &= ~(TC_HASH_FLAG_RANGE_CHECKED | TC_HASH_FLAG_IS_RANGE);
  if (key == SYM_NODE) {
    hash->flags &= ~(TC_HASH_FLAG_HAS_NODE | TC_HASH_FLAG_IS_AST);
  }
  TcValue removed = hash->values[dense];
  hash->keys[dense] = TC_HASH_TOMBSTONE;  // dense hole; compacted on rebuild
  hash->values[dense] = tc_box_nil();
  hash->index[slot] = TC_HASH_SLOT_TOMB;
  hash->count--;
  // Trailing holes can be reclaimed immediately — no index entry
  // references them once tombstoned.
  while (hash->used > 0 && hash->keys[hash->used - 1] == TC_HASH_TOMBSTONE)
    hash->used--;
  return removed;
}


/* Hash freezing mirrors the native flag and traverses hash keys/values,
 * including hashes reached through arrays. The identity set handles cycles. */
static int runtime_freeze_value(TcValue value, TcRuntimeArray *seen, TcError *err) {
  TcValueKind kind = tc_kind(value);
  if (kind != TC_VAL_HASH && kind != TC_VAL_ARRAY) return 1;
  for (int32_t i = 0; i < seen->size; i++)
    if (seen->slots[i] == value) return 1;
  if (!runtime_array_ensure_cap(seen, (size_t)seen->size + 1, err)) return 0;
  seen->slots[seen->size++] = value;
  if (kind == TC_VAL_HASH) {
    TcRuntimeHash *hash = tc_as_hash(value);
    if (hash->flags & TC_HASH_FLAG_FROZEN) return 1;
    hash->flags |= TC_HASH_FLAG_FROZEN;
    for (uint32_t i = 0; i < hash->used; i++) {
      if (hash->keys[i] == TC_HASH_TOMBSTONE) continue;
      if (!runtime_freeze_value(hash->keys[i], seen, err) ||
          !runtime_freeze_value(hash->values[i], seen, err)) return 0;
    }
  } else {
    TcRuntimeArray *array = tc_as_array(value);
    if (array->ebits == 65)
      for (int32_t i = 0; i < array->size; i++)
        if (!runtime_freeze_value(array->slots[array->start + i], seen, err)) return 0;
  }
  return 1;
}

static int string_split_value(TcValue receiver, TcValue sep, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_STRING || tc_kind(sep) != TC_VAL_STRING) {
    tc_error_set(err, "split expects string receiver and separator");
    return 0;
  }
  size_t count = 1;
  if (tc_str_len(sep) > 0) {
    for (size_t i = 0; i + tc_str_len(sep) <= tc_str_len(receiver);) {
      if (memcmp(tc_str_bytes_only(receiver) + i, tc_str_bytes_only(sep), tc_str_len(sep)) == 0) {
        count++;
        i += tc_str_len(sep);
      } else {
        i++;
      }
    }
  }
  TcRuntimeArray *array = runtime_array_new(count, err);
  if (!array) return 0;
  if (tc_str_len(sep) > 0 && count == 1) {
    array->slots[0] = receiver;
    *out = tc_box_array(array);
    return 1;
  }
  size_t part = 0;
  size_t start = 0;
  if (tc_str_len(sep) == 0) {
    for (size_t i = 0; i < tc_str_len(receiver); i++) {
      if (!make_string_value(tc_str_bytes_only(receiver) + i, 1, &array->slots[part++], err)) {
        runtime_array_free(array);
        return 0;
      }
    }
    array->size = part;
  } else {
    for (size_t i = 0; i <= tc_str_len(receiver);) {
      if (i == tc_str_len(receiver) || (i + tc_str_len(sep) <= tc_str_len(receiver) && memcmp(tc_str_bytes_only(receiver) + i, tc_str_bytes_only(sep), tc_str_len(sep)) == 0)) {
        if (!make_string_value(tc_str_bytes_only(receiver) + start, i - start, &array->slots[part++], err)) {
          runtime_array_free(array);
          return 0;
        }
        i += tc_str_len(sep);
        start = i;
      } else {
        i++;
      }
    }
  }
  *out = tc_box_array(array);
  return 1;
}

static int array_join_value(TcValue receiver, TcValue sep, TcValue *out, TcError *err) {
  if (tc_kind(receiver) != TC_VAL_ARRAY || !tc_as_array(receiver) || tc_kind(sep) != TC_VAL_STRING) {
    tc_error_set(err, "join expects array receiver and string separator (got recv=%s sep=%s)",
                 value_type_name(receiver), value_type_name(sep));
    return 0;
  }
  size_t total = 0;
  char **parts = tc_as_array(receiver)->size ? (char **)calloc(tc_as_array(receiver)->size, sizeof(char *)) : NULL;
  size_t *lens = tc_as_array(receiver)->size ? (size_t *)calloc(tc_as_array(receiver)->size, sizeof(size_t)) : NULL;
  if (tc_as_array(receiver)->size && (!parts || !lens)) {
    free(parts);
    free(lens);
    tc_error_set(err, "join allocation failed");
    return 0;
  }
  for (size_t i = 0; i < tc_as_array(receiver)->size; i++) {
    if (!value_to_string_copy(tc_as_array(receiver)->slots[i], &parts[i], &lens[i], err)) {
      for (size_t j = 0; j < i; j++) free(parts[j]);
      free(parts);
      free(lens);
      return 0;
    }
    total += lens[i];
    if (i + 1 < tc_as_array(receiver)->size) total += tc_str_len(sep);
  }
  char *buf = heap_string_alloc(total, err);
  if (!buf) {
    for (size_t i = 0; i < tc_as_array(receiver)->size; i++) free(parts[i]);
    free(parts);
    free(lens);
    return 0;
  }
  size_t at = 0;
  for (size_t i = 0; i < tc_as_array(receiver)->size; i++) {
    memcpy(buf + at, parts[i], lens[i]);
    at += lens[i];
    if (i + 1 < tc_as_array(receiver)->size) {
      memcpy(buf + at, tc_str_bytes_only(sep), tc_str_len(sep));
      at += tc_str_len(sep);
    }
    free(parts[i]);
  }
  free(parts);
  free(lens);
  buf[at] = '\0';
  *out = tc_box_string_bytes(buf, at, 1);
  return 1;
}

static int compare_values_for_sort(const void *a_ptr, const void *b_ptr) {
  TcValue a = *(const TcValue *)a_ptr;
  TcValue b = *(const TcValue *)b_ptr;
  TcValueKind ak = tc_kind(a);
  TcValueKind bk = tc_kind(b);
  if ((ak == TC_VAL_STRING || ak == TC_VAL_SYMBOL) &&
      (bk == TC_VAL_STRING || bk == TC_VAL_SYMBOL)) {
    size_t a_len = tc_str_len(a);
    size_t b_len = tc_str_len(b);
    size_t min = a_len < b_len ? a_len : b_len;
    int cmp = memcmp(tc_str_bytes_only(a), tc_str_bytes_only(b), min);
    if (cmp != 0) return cmp;
    return (a_len > b_len) - (a_len < b_len);
  }
  return (int)ak - (int)bk;
}

static void runtime_array_free(TcRuntimeArray *array) {
  // No-GC: only error-rollback paths hand-free arrays. Once handed to
  // user code the array lives until process exit.
  if (!array) return;
  free(array->slots);
  free(array);
}

static TcRuntimeArray *runtime_argv_new(int argc, char **argv, TcError *err) {
  TcRuntimeArray *array = runtime_array_new((size_t)argc, err);
  if (!array) return NULL;
  for (int i = 0; i < argc; i++) {
    if (!make_string_value(argv[i], strlen(argv[i]), &array->slots[i], err)) {
      runtime_array_free(array);
      return NULL;
    }
  }
  return array;
}

static TcRuntimeObject *runtime_object_new(const char *class_name, size_t class_name_len, TcError *err) {
  TcRuntimeObject *object = (TcRuntimeObject *)calloc(1, sizeof(TcRuntimeObject));
  if (!object) {
    tc_error_set(err, "object allocation failed");
    return NULL;
  }
  // Intern the class name once and store the canonical pointer. Saves
  // a per-object malloc + memcpy and lets object_is_class hit on
  // ptr-equality (interned bytes are unique per content).
  const char *interned = tc_intern(class_name, class_name_len);
  if (!interned) {
    free(object);
    tc_error_set(err, "object class name interning failed");
    return NULL;
  }
  object->class_name = (char *)interned;  // owned by intern table, never freed
  object->class_name_len = class_name_len;
  return object;
}

static TcRuntimeObject *runtime_string_buffer_new(size_t initial_cap, TcError *err) {
  TcRuntimeObject *object = runtime_object_new("StringBuffer", 12, err);
  if (!object) return NULL;
  size_t cap = initial_cap > 0 ? initial_cap : 16;
  object->buffer = (char *)malloc(cap + 1);
  if (!object->buffer) {
    tc_error_set(err, "StringBuffer allocation failed");
    return NULL;
  }
  object->buffer[0] = '\0';
  object->buffer_len = 0;
  object->buffer_cap = cap;

  return object;
}

// Reserve `needed` bytes total in the buffer, growing if necessary. Buffer
// includes a trailing nul, so cap holds (cap + 1) bytes physically.
static int string_buffer_reserve(TcRuntimeObject *object, size_t needed, TcError *err) {
  if (needed <= object->buffer_cap) return 1;
  size_t cap = object->buffer_cap ? object->buffer_cap * 2 : 16;
  while (cap < needed) cap *= 2;
  char *buffer = (char *)realloc(object->buffer, cap + 1);
  if (!buffer) {
    tc_error_set(err, "StringBuffer growth failed");
    return 0;
  }
  object->buffer = buffer;
  object->buffer_cap = cap;
  return 1;
}

// Direct memcpy into the buffer with no temp allocation.
static int string_buffer_append_bytes(TcRuntimeObject *object, const char *bytes, size_t len, TcError *err) {
  if (!string_buffer_reserve(object, object->buffer_len + len, err)) return 0;
  if (len > 0) memcpy(object->buffer + object->buffer_len, bytes, len);
  object->buffer_len += len;
  object->buffer[object->buffer_len] = '\0';
  return 1;
}

static int runtime_string_buffer_append(TcRuntimeObject *object, TcValue value, TcError *err) {
  // Fast paths: avoid the value_to_string_copy malloc for the dominant
  // shapes (string, symbol, int, nil, bool). Roughly 95% of stage 1
  // StringBuffer appends are strings or symbols.
  TcValueKind k = tc_kind(value);
  if (k == TC_VAL_STRING || k == TC_VAL_SYMBOL) {
    return string_buffer_append_bytes(object, tc_str_bytes_only(value), tc_str_len(value), err);
  }
  if (value_is_int(value)) {
    char buf[32];
    int n = snprintf(buf, sizeof(buf), "%lld", (long long)value_as_int(value));
    if (n < 0) {
      tc_error_set(err, "integer string conversion failed");
      return 0;
    }
    return string_buffer_append_bytes(object, buf, (size_t)n, err);
  }
  if (k == TC_VAL_NIL || (k == TC_VAL_WVALUE && tc_as_wvalue(value) == W_NIL)) {
    return 1;  // nil → "" (matches w_to_s in runtime/runtime.c)
  }
  if (k == TC_VAL_WVALUE && tc_as_wvalue(value) == W_TRUE) {
    return string_buffer_append_bytes(object, "true", 4, err);
  }
  if (k == TC_VAL_WVALUE && tc_as_wvalue(value) == W_FALSE) {
    return string_buffer_append_bytes(object, "false", 5, err);
  }
  // Fall back to the general copy-then-append path for arrays, hashes,
  // objects, AST nodes — uncommon enough that the extra alloc doesn't
  // show up in profile.
  char *text = NULL;
  size_t len = 0;
  if (!value_to_string_copy(value, &text, &len, err)) return 0;
  int ok = string_buffer_append_bytes(object, text, len, err);
  free(text);
  return ok;
}


static const char *value_type_name(TcValue value) {
  switch (tc_kind(value)) {
    case TC_VAL_NIL: return "NilClass";
    case TC_VAL_WVALUE:
      if (tc_as_wvalue(value) == W_TRUE || tc_as_wvalue(value) == W_FALSE) return "Boolean";
      if (w_is_int(tc_as_wvalue(value))) return "Int";
      if (w_is_wire_sequence(value)) return "Array";
      return "WValue";
    case TC_VAL_INT: return "Int";
    case TC_VAL_STRING: return "String";
    case TC_VAL_SYMBOL: return "Symbol";
    case TC_VAL_ARRAY: return "Array";
    case TC_VAL_HASH:
      if (hash_is_range(tc_as_hash(value))) return "Range";
      return "Hash";
    case TC_VAL_OBJECT: return tc_as_object(value) ? tc_as_object(value)->class_name : "Object";
    case TC_VAL_AST:
      if (tc_as_ast_ptr(&value)->kind == TC_AST_ARRAY) return "Array";
      if (tc_as_ast_ptr(&value)->kind == TC_AST_HASH) return "Hash";
      if (tc_as_ast_ptr(&value)->kind == TC_AST_STRING) return "String";
      if (tc_as_ast_ptr(&value)->kind == TC_AST_SYMBOL) return "Symbol";
      if (tc_as_ast_ptr(&value)->kind == TC_AST_INT) return "Int";
      if (tc_as_ast_ptr(&value)->kind == TC_AST_BOOL) return "Boolean";
      return "NilClass";
  }
  return "Object";
}

TC_ALWAYS_INLINE int tc_type_of_value(TcValue value, TcValue *out, TcError *err) {
  switch (tc_kind(value)) {
    case TC_VAL_NIL:    *out = TYPE_STR_NIL; return 1;
    case TC_VAL_WVALUE:
      if (value == W_TRUE || value == W_FALSE) { *out = TYPE_STR_BOOL; return 1; }
      if (w_is_int(value)) { *out = TYPE_STR_INT; return 1; }
      if (w_is_wire_sequence(value)) { *out = TYPE_STR_ARRAY; return 1; }
      *out = TYPE_STR_WVALUE;
      return 1;
    case TC_VAL_INT:    *out = TYPE_STR_INT; return 1;
    case TC_VAL_STRING: *out = TYPE_STR_STRING; return 1;
    case TC_VAL_SYMBOL: *out = TYPE_STR_SYMBOL; return 1;
    case TC_VAL_ARRAY:  *out = TYPE_STR_ARRAY; return 1;
    case TC_VAL_HASH:
      *out = hash_is_range(tc_as_hash(value)) ? TYPE_STR_RANGE : TYPE_STR_HASH;
      return 1;
    case TC_VAL_OBJECT: {
      TcRuntimeObject *obj = tc_as_object(value);
      if (!obj || !obj->class_name) { *out = TYPE_STR_OBJECT; return 1; }
      return make_string_value(obj->class_name, obj->class_name_len, out, err);
    }
    case TC_VAL_AST:
      switch (tc_as_ast_ptr(&value)->kind) {
        case TC_AST_ARRAY:  *out = TYPE_STR_ARRAY; return 1;
        case TC_AST_HASH:   *out = TYPE_STR_HASH; return 1;
        case TC_AST_STRING: *out = TYPE_STR_STRING; return 1;
        case TC_AST_SYMBOL: *out = TYPE_STR_SYMBOL; return 1;
        case TC_AST_INT:    *out = TYPE_STR_INT; return 1;
        case TC_AST_BOOL:   *out = TYPE_STR_BOOL; return 1;
        default:            *out = TYPE_STR_NIL; return 1;
      }
  }
  *out = TYPE_STR_OBJECT;
  return 1;
}

static inline size_t tc_fmt_i64_dec(int64_t val, char out[24]) {
  uint64_t u = val < 0 ? (0ULL - (uint64_t)val) : (uint64_t)val;
  char rev[24];
  size_t n = 0;
  do {
    rev[n++] = (char)('0' + (u % 10u));
    u /= 10u;
  } while (u != 0);
  size_t pos = 0;
  if (val < 0) out[pos++] = '-';
  while (n > 0) out[pos++] = rev[--n];
  return pos;
}

static inline TcValue tc_compact_int_raw_str(WValue node) {
  char dec_buf[24];
  size_t n = tc_fmt_i64_dec(w_node_compact_int(node), dec_buf);
  const char *p = tc_intern(dec_buf, n);
  if (!p) return W_NIL;
  return tc_box_string_bytes(p, n, 0);
}

TC_ALWAYS_INLINE TcValue tc_packed_node_kind(WValue node) {
  int kid = w_node_kind(node);
  if (kid >= 1 && kid <= (int)W_AST_KIND_MAX) return g_ast_kind_sym[kid];
  return W_NIL;
}

TC_ALWAYS_INLINE TcValue tc_packed_node_get(WValue node, TcValue sym) {
  int kid = w_node_kind(node);
  if (kid >= 1 && kid <= (int)W_AST_KIND_MAX) {
    uint8_t storage = W_AST_KIND_STORAGE[kid];
    if (storage == W_AST_STORAGE_SLAB || storage == W_AST_STORAGE_CACHED) {
      uint8_t count = W_AST_KIND_FIELD_COUNT[kid];
      const TcValue *fields = g_ast_field_sym[kid];
      for (uint8_t i = 0; i < count; i++) {
        if (fields[i] == sym) return w_node_field_load(node, (int64_t)i);
      }
    } else if (storage == W_AST_STORAGE_INTERN) {
      if (g_ast_field_sym[kid][0] == sym) {
        uint64_t sv = w_ast_intern_value_of((uint64_t)node);
        return sv != 0 ? (TcValue)sv : W_NIL;
      }
    } else if (storage == W_AST_STORAGE_COMPACT_INT) {
      if (g_ast_field_sym[kid][0] == sym) {
        return int_value(w_node_compact_int(node));
      }
    } else if (storage == W_AST_STORAGE_COMPACT_INT_DEC) {
      if (g_ast_field_sym[kid][0] == sym) {
        return int_value(w_node_compact_int(node));
      }
      if (g_ast_field_sym[kid][1] == sym) {
        return tc_compact_int_raw_str(node);
      }
    } else if (storage == W_AST_STORAGE_INLINE) {
      if (g_ast_field_sym[kid][0] == sym) {
        return int_value((int64_t)w_node_offset(node));
      }
    }
  }
  if (sym == SYM_LOC) {
    WValue r = w_ast_span_get_one(node, 0);
    if (r != W_UNDEF) return r;
  }
  if (sym == SYM_LOC_END) {
    WValue r = w_ast_span_get_one(node, 1);
    if (r != W_UNDEF) return r;
  }
  if (sym == SYM_LOWERING_ANALYSIS) return w_ast_analysis_get(node);
  if (sym == SYM_IVAR_OFFSETS)      return w_ast_ivar_offsets_get(node);
  if (sym == SYM_IVAR_COUNT)        return w_ast_ivar_count_get(node);
  return w_ast_sparse_get(node, (int64_t)sym);
}

TC_ALWAYS_INLINE TcValue tc_packed_node_set(WValue node, TcValue sym, TcValue value) {
  int kid = w_node_kind(node);
  if (kid >= 1 && kid <= (int)W_AST_KIND_MAX) {
    uint8_t storage = W_AST_KIND_STORAGE[kid];
    if (storage == W_AST_STORAGE_SLAB || storage == W_AST_STORAGE_CACHED) {
      uint8_t count = W_AST_KIND_FIELD_COUNT[kid];
      const TcValue *fields = g_ast_field_sym[kid];
      for (uint8_t i = 0; i < count; i++) {
        if (fields[i] == sym) {
          w_node_field_store(node, (int64_t)i, value);
          return value;
        }
      }
    } else if (storage == W_AST_STORAGE_INTERN || storage == W_AST_STORAGE_INLINE ||
               storage == W_AST_STORAGE_COMPACT_INT) {
      if (g_ast_field_sym[kid][0] == sym) return value;
    } else if (storage == W_AST_STORAGE_COMPACT_INT_DEC) {
      if (g_ast_field_sym[kid][0] == sym || g_ast_field_sym[kid][1] == sym) return value;
    }
  }
  if (sym == SYM_LOC) {
    if (w_ast_span_set_one(node, 0, value)) return value;
  }
  if (sym == SYM_LOC_END) {
    if (w_ast_span_set_one(node, 1, value)) return value;
  }
  if (sym == SYM_LOWERING_ANALYSIS) return w_ast_analysis_set(node, value);
  if (sym == SYM_IVAR_OFFSETS)      return w_ast_ivar_offsets_set(node, value);
  if (sym == SYM_IVAR_COUNT)        return w_ast_ivar_count_set(node, value);
  return w_ast_sparse_set(node, (int64_t)sym, value);
}

TC_ALWAYS_INLINE int tc_is_percent_temp_str(TcValue v) {
  return tc_kind(v) == TC_VAL_STRING && tc_str_len(v) > 0 && tc_str_bytes_only(v)[0] == '%';
}

static TcRuntimeArray *g_wire_temp_operands_arr = NULL;

static int tc_wire_temp_operands(TcValue wire, TcValue *out, TcError *err) {
  if (!g_wire_temp_operands_arr) {
    g_wire_temp_operands_arr = runtime_array_new(32, err);
    if (!g_wire_temp_operands_arr) return 0;
  }
  TcRuntimeArray *arr = g_wire_temp_operands_arr;
  arr->size = 0;

  int64_t count = w_wire_field_count(wire);
  for (int64_t fi = 0; fi < count; fi++) {
    TcValue sym = w_wire_field_symbol_at(wire, fi);
    TcValue value = w_wire_field_value_at(wire, fi);
    if (sym == SYM_TEMP || value == W_NIL) continue;
    if (w_is_wire_sequence(value)) {
      int64_t seq_count = w_wire_sequence_size(value);
      for (int64_t si = 0; si < seq_count; si++) {
        TcValue item = w_wire_sequence_get(value, si);
        if (tc_is_percent_temp_str(item)) {
          if (!runtime_array_ensure_cap(arr, (size_t)arr->size + 1, err)) return 0;
          arr->slots[arr->size++] = item;
        } else if (tc_kind(item) == TC_VAL_HASH && tc_as_hash(item)) {
          TcValue iv = hash_get_value(tc_as_hash(item), SYM_VALUE);
          if (tc_is_percent_temp_str(iv)) {
            if (!runtime_array_ensure_cap(arr, (size_t)arr->size + 1, err)) return 0;
            arr->slots[arr->size++] = iv;
          }
        } else if (tc_kind(item) == TC_VAL_ARRAY) {
          *out = W_NIL;
          return 1;
        }
      }
    } else if (tc_is_percent_temp_str(value)) {
      if (!runtime_array_ensure_cap(arr, (size_t)arr->size + 1, err)) return 0;
      arr->slots[arr->size++] = value;
    } else if (tc_kind(value) == TC_VAL_ARRAY || tc_kind(value) == TC_VAL_HASH) {
      *out = W_NIL;
      return 1;
    }
  }
  *out = tc_box_array(arr);
  return 1;
}

TC_ALWAYS_INLINE TcValue tc_ast_kind(TcValue node) {
  if (node == W_NIL) return W_NIL;
  if (w_is_node(node)) return tc_packed_node_kind(node);
  if (tc_kind(node) == TC_VAL_HASH) {
    TcRuntimeHash *h = tc_as_hash(node);
    if (!h || !(h->flags & TC_HASH_FLAG_HAS_NODE)) return W_NIL;
    if (h->used > 0 && h->keys[0] == SYM_NODE) return h->values[0];
    return hash_get_value(h, SYM_NODE);
  }
  return W_NIL;
}

TC_ALWAYS_INLINE TcValue tc_ast_get(TcValue node, TcValue sym) {
  if (node == W_NIL) return W_NIL;
  if (w_is_node(node)) return tc_packed_node_get(node, sym);
  if (tc_kind(node) == TC_VAL_HASH) {
    TcRuntimeHash *h = tc_as_hash(node);
    return h ? hash_get_value(h, sym) : W_NIL;
  }
  return W_NIL;
}

TC_ALWAYS_INLINE int tc_ast_set(TcValue node, TcValue sym, TcValue value, TcValue *out, TcError *err) {
  if (node == W_NIL) { *out = W_NIL; return 1; }
  if (w_is_node(node)) {
    *out = tc_packed_node_set(node, sym, value);
    return 1;
  }
  if (tc_kind(node) == TC_VAL_HASH) {
    TcRuntimeHash *h = tc_as_hash(node);
    if (h && !hash_set_value(h, sym, value, err)) return 0;
    *out = value;
    return 1;
  }
  *out = value;
  return 1;
}

TC_ALWAYS_INLINE int tc_is_ast_node(TcValue x) {
  if (x == W_NIL) return 0;
  if (w_is_node(x)) return 1;
  if (tc_kind(x) == TC_VAL_HASH) {
    TcRuntimeHash *h = tc_as_hash(x);
    return h && (h->flags & TC_HASH_FLAG_HAS_NODE) != 0;
  }
  return 0;
}

static int ast_hash_lookup(TcAstValue ast, TcValue key, TcValue *out, TcError *err);

static int ast_to_value(TcAstValue ast, TcValue *out, TcError *err) {
  switch (ast.kind) {
    case TC_AST_NIL:
      *out = tc_box_nil();
      return 1;
    case TC_AST_BOOL:
      *out = tc_box_wvalue(ast.as.boolean ? W_TRUE : W_FALSE);
      return 1;
    case TC_AST_INT:
      *out = int_value(ast.as.integer);
      return 1;
    case TC_AST_STRING: {
      // AST strings live in the AST arena as raw bytes (no TcHeapString
      // header). tc_box_string_bytes recovers the header via offsetof,
      // so we have to materialize one — copy the bytes into a fresh
      // tc_heap_string_alloc block before boxing. Symbols go through
      // tc_intern which already does this.
      char *copy = tc_heap_string_alloc(ast.as.string.len, 0, err);
      if (!copy) return 0;
      if (ast.as.string.len > 0) memcpy(copy, ast.as.string.bytes, ast.as.string.len);
      *out = tc_box_string_bytes(copy, ast.as.string.len, 0);
      return 1;
    }
    case TC_AST_SYMBOL: {
      const char *interned = tc_intern(ast.as.string.bytes, ast.as.string.len);
      if (!interned) {
        tc_error_set(err, "ast_to_value: symbol intern failed");
        return 0;
      }
      *out = tc_box_symbol_bytes(interned, ast.as.string.len, 0);
      return 1;
    }
    case TC_AST_ARRAY:
    case TC_AST_HASH:
      *out = tc_box_ast(ast, err);
      return tc_kind(*out) == TC_VAL_AST;
  }
  *out = tc_box_nil();
  return 1;
}

/* Multiple assignment spread (TC_OP_DESTRUCTURE): an Array (runtime or AST)
 * spreads, anything else is a one-element list. */
static int64_t destructure_size(TcValue src) {
  if (tc_kind(src) == TC_VAL_ARRAY) return tc_as_array(src) ? (int64_t)tc_as_array(src)->size : 0;
  if (tc_kind(src) == TC_VAL_AST && tc_as_ast_ptr(&src)->kind == TC_AST_ARRAY)
    return tc_as_ast_ptr(&src)->as.array ? (int64_t)tc_as_ast_ptr(&src)->as.array->count : 0;
  return 1;
}

static int destructure_elem(TcValue src, int64_t i, TcValue *out, TcError *err) {
  *out = tc_box_nil();
  if (i < 0 || i >= destructure_size(src)) return 1;
  if (tc_kind(src) == TC_VAL_ARRAY) {
    *out = tc_as_array(src)->slots[i];
    return 1;
  }
  if (tc_kind(src) == TC_VAL_AST && tc_as_ast_ptr(&src)->kind == TC_AST_ARRAY)
    return ast_to_value(tc_as_ast_ptr(&src)->as.array->items[i], out, err);
  *out = src;
  return 1;
}

// AST → runtime conversion cache. Keys are TcAstHash * / TcAstArray *
// — the underlying aggregate pointers, which live in the AST arena and
// stay stable across the many TcAstValue struct copies that tc_box_ast
// produces while traversing the tree. Values are the runtime
// hashes/arrays we materialised on first conversion.
//
// Caching by the wrapping TcAstValue * doesn't work: each ast_to_value
// of a hash/array allocates a fresh TcAstValue (tc_box_ast in
// ast_value.c), so the same logical AST node has many pointer aliases.
// The .as.hash / .as.array fields are simple pointer copies on struct
// assignment, so they survive boxing identically.
//
// Concrete failure mode this prevents: in compiler/lib/lowering.w, the
// pre-pass and lower_class_def both store the same AST class_def into
// known_classes. Without caching, each store materialises a fresh
// runtime hash, dropping any `:ivar_offsets` mutation between them.
// Native sees one shared hash; the cache reproduces that identity.
//
// Open-addressing hash table with linear probing. Capacity is a power
// of two, kept at <=50% load. The compile of compiler/tungsten.w
// promotes ~130k unique AST aggregates; a linear-scan cache turned
// every lookup into a 65k-comparison scan and accounted for ~49% of
// stage-1 wallclock. Hashing collapses each lookup to ~1 probe.
typedef struct {
  void *key;       // TcAstHash * or TcAstArray *; NULL = empty slot
  TcValue value;
} AstRuntimeCacheEntry;

static AstRuntimeCacheEntry *g_ast_rt_cache = NULL;
static size_t g_ast_rt_cache_count = 0;
static size_t g_ast_rt_cache_cap = 0;  // always power of two

static inline size_t ast_rt_hash(void *key) {
  // Pointer hash: arena allocations are 16-byte aligned (low 4 bits
  // are zero), so shift before mixing. xorshift-ish mix from
  // splitmix64 — cheap and good enough for pointer keys.
  uintptr_t x = (uintptr_t)key >> 4;
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
  x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
  x =  x ^ (x >> 31);
  return (size_t)x;
}

static int ast_rt_cache_grow(TcError *err) {
  size_t new_cap = g_ast_rt_cache_cap == 0 ? 256 : g_ast_rt_cache_cap * 2;
  AstRuntimeCacheEntry *grown = (AstRuntimeCacheEntry *)
      calloc(new_cap, sizeof(AstRuntimeCacheEntry));
  if (!grown) {
    tc_error_set(err, "ast_to_runtime: cache calloc failed");
    return 0;
  }
  size_t mask = new_cap - 1;
  for (size_t i = 0; i < g_ast_rt_cache_cap; i++) {
    void *k = g_ast_rt_cache[i].key;
    if (!k) continue;
    size_t slot = ast_rt_hash(k) & mask;
    while (grown[slot].key) slot = (slot + 1) & mask;
    grown[slot] = g_ast_rt_cache[i];
  }
  free(g_ast_rt_cache);
  g_ast_rt_cache = grown;
  g_ast_rt_cache_cap = new_cap;
  return 1;
}

static int ast_rt_cache_lookup(void *key, TcValue *out) {
  if (!key || g_ast_rt_cache_cap == 0) return 0;
  size_t mask = g_ast_rt_cache_cap - 1;
  size_t slot = ast_rt_hash(key) & mask;
  while (g_ast_rt_cache[slot].key) {
    if (g_ast_rt_cache[slot].key == key) {
      *out = g_ast_rt_cache[slot].value;
      return 1;
    }
    slot = (slot + 1) & mask;
  }
  return 0;
}

static int ast_rt_cache_store(void *key, TcValue value, TcError *err) {
  if (!key) return 1;
  // Keep load factor <= 0.5 to bound probe length.
  if ((g_ast_rt_cache_count + 1) * 2 > g_ast_rt_cache_cap) {
    if (!ast_rt_cache_grow(err)) return 0;
  }
  size_t mask = g_ast_rt_cache_cap - 1;
  size_t slot = ast_rt_hash(key) & mask;
  while (g_ast_rt_cache[slot].key) {
    if (g_ast_rt_cache[slot].key == key) {
      // Pre-existing — overwrite (e.g. recursive store-before-recurse).
      g_ast_rt_cache[slot].value = value;
      return 1;
    }
    slot = (slot + 1) & mask;
  }
  g_ast_rt_cache[slot].key = key;
  g_ast_rt_cache[slot].value = value;
  g_ast_rt_cache_count++;
  return 1;
}

// Deep-convert an AST value into runtime equivalents. Unlike ast_to_value,
// composite kinds (ARRAY/HASH) become mutable TcRuntimeArray / TcRuntimeHash
// rather than another TC_VAL_AST wrapping. Used at the TcRuntimeHash store
// boundary so values that cross into mutable storage become mutable.
//
// Without this, the C VM's `[]=` on TC_VAL_AST hashes silently no-ops (the
// dispatch table only handles TC_VAL_HASH and TC_VAL_ARRAY), which broke
// `mod[:known_classes][cname][:ivar_offsets] = ...` in the bootstrap and
// forced the slow string-keyed ivar lookup path on every method body
// (1183 w_ivar_get_wv calls in stage1.ll vs 1 in stage2).
//
// Also used by TUNGSTEN_C_FAST_PARSE (fast_load.c) to hand Loader a runtime
// Program hash after C-side lex/parse of compiler sources.
static int ast_to_runtime(TcAstValue *ast, TcValue *out, TcError *err) {
  switch (ast->kind) {
    case TC_AST_NIL:
    case TC_AST_BOOL:
    case TC_AST_INT:
    case TC_AST_STRING:
    case TC_AST_SYMBOL:
      // Scalars match ast_to_value: no aggregate to materialize, no
      // identity to preserve (no caching needed).
      return ast_to_value(*ast, out, err);
    case TC_AST_ARRAY: {
      // Cache by the underlying TcAstArray * — stable across box copies.
      void *cache_key = ast->as.array;
      if (ast_rt_cache_lookup(cache_key, out)) return 1;
      size_t n = ast->as.array ? ast->as.array->count : 0;
      TcRuntimeArray *arr = runtime_array_new(n, err);
      if (!arr) return 0;
      *out = tc_box_array(arr);
      // Store BEFORE recursing so cycles (if any) terminate.
      if (!ast_rt_cache_store(cache_key, *out, err)) return 0;
      for (size_t i = 0; i < n; i++) {
        if (!ast_to_runtime(&ast->as.array->items[i], &arr->slots[i], err)) {
          return 0;
        }
      }
      arr->size = n;
      return 1;
    }
    case TC_AST_HASH: {
      void *cache_key = ast->as.hash;
      if (ast_rt_cache_lookup(cache_key, out)) return 1;
      size_t n = ast->as.hash ? ast->as.hash->count : 0;

      // Materialize schema AST nodes directly as W_PACKED_NODE handles so the
      // C VM's O(1) w_is_node fast paths apply to TUNGSTEN_C_FAST_PARSE trees.
      if (builtin_names_ready && n >= 1) {
        int kid = 0;
        int has_loc_bits = 0;
        for (size_t i = 0; i < n; i++) {
          const char *kb = ast->as.hash->items[i].key;
          if (!kb) continue;
          if (kb[0] == 'n' && strcmp(kb, "node") == 0) {
            TcAstValue *nv = &ast->as.hash->items[i].value;
            if (nv->kind == TC_AST_SYMBOL || nv->kind == TC_AST_STRING) {
              const char *nb = nv->as.string.bytes;
              size_t nl = nv->as.string.len;
              if (nv->kind == TC_AST_SYMBOL && nl > 0 && nb[0] == ':') {
                nb++;
                nl--;
              }
              kid = ast_schema_kind_for_name(nb, nl);
            }
          } else if (kb[0] == 'l' && strcmp(kb, "loc_bits") == 0 &&
                     ast->as.hash->items[i].value.kind == TC_AST_INT) {
            has_loc_bits = 1;
          }
        }
        if (kid >= 1 && kid <= (int)W_AST_KIND_MAX) {
          uint8_t storage = W_AST_KIND_STORAGE[kid];
          if (storage == W_AST_STORAGE_SLAB) {
            uint32_t width = W_AST_KIND_WIDTH[kid];
            int sc = width <= 2 ? 0 : (width == 3 ? 1 : 2);
            WValue pnode = w_node_alloc(kid, sc);
            for (uint32_t s = 0; s < width; s++) {
              w_node_field_store(pnode, (int64_t)s, W_NIL);
            }
            *out = (TcValue)pnode;
            if (!ast_rt_cache_store(cache_key, *out, err)) return 0;
            for (size_t i = 0; i < n; i++) {
              const char *key_bytes = ast->as.hash->items[i].key;
              if (!key_bytes) continue;
              size_t key_len = strlen(key_bytes);
              if (key_len == 4 && memcmp(key_bytes, "node", 4) == 0) continue;
              if (key_len == 8 && memcmp(key_bytes, "loc_bits", 8) == 0 &&
                  ast->as.hash->items[i].value.kind == TC_AST_INT) {
                TcValue loc_val = (TcValue)(uint64_t)ast->as.hash->items[i].value.as.integer;
                tc_packed_node_set(pnode, SYM_LOC, loc_val);
                continue;
              }
              if (has_loc_bits &&
                  ((key_len == 4 && memcmp(key_bytes, "line", 4) == 0) ||
                   (key_len == 3 && memcmp(key_bytes, "col", 3) == 0))) {
                continue;
              }
              const char *interned = tc_intern(key_bytes, key_len);
              if (!interned) {
                tc_error_set(err, "ast_to_runtime: symbol intern failed");
                return 0;
              }
              TcValue key_v = tc_box_symbol_bytes(interned, key_len, 0);
              TcValue val_v;
              TcAstValue *item = &ast->as.hash->items[i].value;
              if (key_len == 10 && memcmp(key_bytes, "type_hints", 10) == 0 &&
                  item->kind == TC_AST_HASH && item->as.hash) {
                void *hint_cache_key = item->as.hash;
                if (!ast_rt_cache_lookup(hint_cache_key, &val_v)) {
                  size_t hn = item->as.hash->count;
                  TcRuntimeHash *hh = runtime_hash_new(hn, err);
                  if (!hh) return 0;
                  val_v = tc_box_hash(hh);
                  if (!ast_rt_cache_store(hint_cache_key, val_v, err)) return 0;
                  for (size_t hi = 0; hi < hn; hi++) {
                    const char *hk = item->as.hash->items[hi].key;
                    size_t hk_len = hk ? strlen(hk) : 0;
                    TcValue hkey;
                    if (!make_string_value(hk ? hk : "", hk_len, &hkey, err)) return 0;
                    TcValue hval;
                    if (!ast_to_runtime(&item->as.hash->items[hi].value, &hval, err)) return 0;
                    if (!hash_set_value(hh, hkey, hval, err)) return 0;
                  }
                }
                tc_packed_node_set(pnode, key_v, val_v);
                continue;
              }
              if (!ast_to_runtime(item, &val_v, err)) return 0;
              tc_packed_node_set(pnode, key_v, val_v);
            }
            return 1;
          } else if (storage == W_AST_STORAGE_INTERN && W_AST_KIND_FIELD_COUNT[kid] == 1) {
            const char *fname = W_AST_KIND_FIELDS[kid][0];
            TcAstValue *fval = NULL;
            int pure = 1;
            for (size_t i = 0; i < n; i++) {
              const char *kb = ast->as.hash->items[i].key;
              if (!kb) continue;
              if (strcmp(kb, "node") == 0 || strcmp(kb, "line") == 0) continue;
              if (fname && strcmp(kb, fname) == 0 &&
                  ast->as.hash->items[i].value.kind == TC_AST_STRING) {
                fval = &ast->as.hash->items[i].value;
              } else {
                pure = 0;
                break;
              }
            }
            if (pure && fval) {
              TcValue str_v;
              if (!ast_to_value(*fval, &str_v, err) || tc_kind(str_v) != TC_VAL_STRING) return 0;
              *out = (TcValue)w_ast_intern_node_bytes(
                  kid, tc_str_bytes_only(str_v), tc_str_len(str_v), (uint64_t)str_v);
              return ast_rt_cache_store(cache_key, *out, err);
            }
          } else if (storage == W_AST_STORAGE_SINGLETON) {
            int pure = 1;
            for (size_t i = 0; i < n; i++) {
              const char *kb = ast->as.hash->items[i].key;
              if (!kb || (strcmp(kb, "node") != 0 && strcmp(kb, "line") != 0)) {
                pure = 0;
                break;
              }
            }
            if (pure) {
              *out = (TcValue)(kid < 32 ? w_box_node_compact(kid, 0)
                                        : w_box_node(kid, 0, 0));
              return ast_rt_cache_store(cache_key, *out, err);
            }
          } else if (storage == W_AST_STORAGE_CACHED && kid == 39) {
            TcAstValue *bval = NULL;
            int pure = 1;
            for (size_t i = 0; i < n; i++) {
              const char *kb = ast->as.hash->items[i].key;
              if (!kb) continue;
              if (strcmp(kb, "node") == 0 || strcmp(kb, "line") == 0) continue;
              if (strcmp(kb, "value") == 0 &&
                  ast->as.hash->items[i].value.kind == TC_AST_BOOL) {
                bval = &ast->as.hash->items[i].value;
              } else {
                pure = 0;
                break;
              }
            }
            if (pure && bval) {
              *out = (TcValue)w_ast_bool_cached(bval->as.boolean ? 1 : 0);
              return ast_rt_cache_store(cache_key, *out, err);
            }
          }
        }
      }

      TcRuntimeHash *h = runtime_hash_new(n, err);
      if (!h) return 0;
      *out = tc_box_hash(h);
      if (!ast_rt_cache_store(cache_key, *out, err)) return 0;
      for (size_t i = 0; i < n; i++) {
        // AST hash keys are raw cstrings (e.g. "node", "name"). The compiler
        // builds these hashes with symbol-keyed literals like {node: ...},
        // so promote the cstring to an interned symbol value.
        const char *key_bytes = ast->as.hash->items[i].key;
        if (!key_bytes) key_bytes = "";
        size_t key_len = strlen(key_bytes);
        /* `loc_bits` carries a fully tagged W_PACKED_LOCATION bit pattern
         * (FileOffset mode) that parse_ast.c stamped on call/raise nodes.
         * Surface it as `:loc` holding the RAW WValue — TcValue IS WValue,
         * so lowering's ast_get(node, :loc) and the w_unbox_location_*
         * ccalls see exactly what a canon-parsed slab node's :loc holds. */
        if (key_len == 8 && memcmp(key_bytes, "loc_bits", 8) == 0 &&
            ast->as.hash->items[i].value.kind == TC_AST_INT) {
          TcValue loc_key_v = SYM_LOC;
          if (loc_key_v == W_NIL) {
            const char *loc_key = tc_intern("loc", 3);
            if (!loc_key) {
              tc_error_set(err, "ast_to_runtime: symbol intern failed");
              return 0;
            }
            loc_key_v = tc_box_symbol_bytes(loc_key, 3, 0);
          }
          TcValue loc_val = (TcValue)(uint64_t)ast->as.hash->items[i].value.as.integer;
          if (!hash_set_value(h, loc_key_v, loc_val, err)) return 0;
          continue;
        }
        const char *interned = tc_intern(key_bytes, key_len);
        if (!interned) {
          tc_error_set(err, "ast_to_runtime: symbol intern failed");
          return 0;
        }
        TcValue key_v = tc_box_symbol_bytes(interned, key_len, 0);
        TcValue val_v;
        TcAstValue *item = &ast->as.hash->items[i].value;
        if (key_len == 10 && memcmp(key_bytes, "type_hints", 10) == 0 &&
            item->kind == TC_AST_HASH && item->as.hash) {
          // The type_hints map is DATA keyed by variable/param NAME —
          // the canonical parser builds it with STRING keys
          // (consume_type_hints: result[clean] = type.to_sym), and
          // symbol and string keys are distinct in runtime hashes.
          // Blanket symbol promotion here made every `## type: names`
          // hint invisible to populate_definition_var_types, so typed
          // hot loops (the lex64 tokenizer) compiled fully boxed and
          // dynamic. Keep this one child hash string-keyed.
          void *hint_cache_key = item->as.hash;
          if (ast_rt_cache_lookup(hint_cache_key, &val_v)) {
            if (!hash_set_value(h, key_v, val_v, err)) return 0;
            continue;
          }
          size_t hn = item->as.hash->count;
          TcRuntimeHash *hh = runtime_hash_new(hn, err);
          if (!hh) return 0;
          val_v = tc_box_hash(hh);
          if (!ast_rt_cache_store(hint_cache_key, val_v, err)) return 0;
          for (size_t hi = 0; hi < hn; hi++) {
            const char *hk = item->as.hash->items[hi].key;
            size_t hk_len = hk ? strlen(hk) : 0;
            TcValue hkey;
            if (!make_string_value(hk ? hk : "", hk_len, &hkey, err)) return 0;
            TcValue hval;
            if (!ast_to_runtime(&item->as.hash->items[hi].value, &hval, err)) return 0;
            if (!hash_set_value(hh, hkey, hval, err)) return 0;
          }
          if (!hash_set_value(h, key_v, val_v, err)) return 0;
          continue;
        }
        if (!ast_to_runtime(item, &val_v, err)) return 0;
        if (!hash_set_value(h, key_v, val_v, err)) return 0;
      }
      return 1;
    }
  }
  *out = tc_box_nil();
  return 1;
}

/* Public wrapper for fast_load.c (TUNGSTEN_C_FAST_PARSE bootstrap path). */
int tc_vm_ast_to_runtime(TcAstValue *ast, TcValue *out, TcError *err) {
  if (!builtin_names_ready && !intern_builtin_names(err)) return 0;
  return ast_to_runtime(ast, out, err);
}

static int ast_hash_lookup(TcAstValue ast, TcValue key, TcValue *out, TcError *err) {
  if (ast.kind != TC_AST_HASH || !ast.as.hash) {
    *out = tc_box_nil();
    return 1;
  }
  const char *key_bytes = NULL;
  size_t key_len = 0;
  if (tc_kind(key) == TC_VAL_SYMBOL || tc_kind(key) == TC_VAL_STRING) {
    key_bytes = tc_str_bytes_only(key);
    key_len = tc_str_len(key);
  } else {
    *out = tc_box_nil();
    return 1;
  }
  for (size_t i = 0; i < ast.as.hash->count; i++) {
    if (strlen(ast.as.hash->items[i].key) == key_len &&
        memcmp(ast.as.hash->items[i].key, key_bytes, key_len) == 0) {
      return ast_to_value(ast.as.hash->items[i].value, out, err);
    }
  }
  *out = tc_box_nil();
  return 1;
}

static int find_local_slot(const TcChunk *chunk, const char *name, size_t len) {
  TcLocalName *entries = chunk->locals;
  for (size_t i = 0; i < chunk->local_count; i++) {
    if (entries[i].len == len && memcmp(entries[i].name, name, len) == 0) return (int)i;
  }
  return -1;
}

// Hot-path helper for the canonical "self" slot. Method dispatch (CALL on
// a TC_VAL_OBJECT receiver) and IVAR_GET / IVAR_SET all need to find the
// `self` local on every invocation. The slot is fixed once compile is
// done, so cache the first lookup on the chunk and read it from there.
// -2 means "not yet computed"; -1 means "no self in this chunk".
static inline int find_self_slot(TcChunk *chunk) {
  int cached = chunk->self_slot_cache;
  if (cached != -2) return cached;
  cached = find_local_slot(chunk, "self", 4);
  chunk->self_slot_cache = cached;
  return cached;
}

/* `node.size` on a slab AST node is a FIELD read, not a length: TypedArrayNew
 * and TypedArray carry `size` (the element-count expression) in the schema,
 * and the native compiler lowers the call to that field load. The SIZE_OF
 * specialization (ast_compile.c) cannot see the receiver's type, so packed
 * nodes are resolved here exactly as AstNode#method_missing -> ast_get would
 * answer: the schema field when the kind has one, nil otherwise. Answering 0
 * instead made the promotion analysis (mark_subtree_escape walks node.size)
 * disagree between stage 0 and stage 1, breaking stage identity on any
 * typed-array allocation sized by a local. */
static TcValue tc_size_of_packed_node(WValue node) {
  int kid = w_node_kind(node);
  if (kid >= 1 && kid <= (int)W_AST_KIND_MAX && W_AST_KIND_STORAGE[kid] == W_AST_STORAGE_SLAB) {
    for (uint8_t i = 0; i < W_AST_KIND_FIELD_COUNT[kid]; i++) {
      const char *field = W_AST_KIND_FIELDS[kid][i];
      if (field && strcmp(field, "size") == 0)
        return tc_box_wvalue(w_node_field_load(node, (int64_t)i));
    }
  }
  return tc_box_nil();
}

static int vm_call_function(TcVm *vm, TcFunction *fn, TcValue *args, uint32_t argc, TcValue self,
                            int has_self, TcValue override, int has_override, TcError *err) {
  if (vm->call_depth >= sizeof(vm->frames) / sizeof(vm->frames[0])) {
    tc_error_set(err, "call stack overflow");
    return 0;
  }
  size_t local_count = vm->chunk->local_count;
  size_t depth = vm->call_depth;
  // Save only the slots this fn writes (precomputed at chunk finalize).
  // Values are packed sequentially into a fixed-width slice per depth.
  // Falls back to a full-locals copy if analysis did not complete.
  if (fn->touched_slots_analyzed && fn->touched_slot_count > 0) {
    // Combined save + reset: each touched slot is captured into the pool
    // and zeroed in the same iteration. Two passes used to walk the
    // touched_slots array twice — folding them halves the loop overhead
    // and keeps the load/store paired in the cpu's reorder buffer.
    TcValue *slot_base = vm->saved_locals_pool + depth * vm->saved_locals_stride;
    TcValue nil_v = tc_box_nil();
    for (uint32_t i = 0; i < fn->touched_slot_count; i++) {
      uint32_t slot = fn->touched_slots[i];
      slot_base[i] = vm->locals[slot];
      vm->locals[slot] = nil_v;
    }
    vm->frames[depth].saved_locals_active = 1;
  } else if (!fn->touched_slots_analyzed && local_count > 0) {
    memcpy(vm->saved_locals_pool + depth * vm->saved_locals_stride, vm->locals,
           local_count * sizeof(TcValue));
    vm->frames[depth].saved_locals_active = 1;
  } else {
    vm->frames[depth].saved_locals_active = 0;
  }
  if (!fn->touched_slots_analyzed &&
      vm->chunk->local_count > vm->chunk->global_count) {
    size_t first_local = vm->chunk->global_count;
    if (first_local > vm->chunk->local_count) first_local = vm->chunk->local_count;
    memset(vm->locals + first_local, 0, (vm->chunk->local_count - first_local) * sizeof(TcValue));
  }
  if (has_self) {
    int self_slot = find_self_slot(vm->chunk);
    if (self_slot >= 0) vm->locals[self_slot] = self;
  }
  for (uint32_t i = 0; i < fn->arity; i++) {
    vm->locals[fn->param_slots[i]] = i < argc ? args[i] : tc_box_nil();
  }
  vm->call_depth++;
  vm->frames[depth].return_ip = vm->ip;
  vm->frames[depth].function = fn;
  vm->frames[depth].has_return_override = has_override;
  vm->frames[depth].return_override = override;
  vm->ip = fn->entry;
  return 1;
}

static int int_binary(TcVm *vm, uint8_t op, TcError *err) {
  TcValue b = pop(vm);
  TcValue a = pop(vm);
  if (op == TC_OP_EQ || op == TC_OP_NEQ) {
    int eq = value_equal(a, b);
    return push(vm, tc_box_wvalue((op == TC_OP_EQ ? eq : !eq) ? W_TRUE : W_FALSE), err);
  }
  if (op == TC_OP_ADD && tc_kind(a) == TC_VAL_STRING) {
    TcValue out;
    if (!concat_values(a, b, &out, err)) return 0;
    return push(vm, out, err);
  }
  if (op == TC_OP_ADD && tc_kind(a) == TC_VAL_OBJECT && object_is_class(tc_as_object(a), "StringBuffer", 12)) {
    if (!runtime_string_buffer_append(tc_as_object(a), b, err)) return 0;
    return push(vm, a, err);
  }
  if (op == TC_OP_LT || op == TC_OP_LTE || op == TC_OP_GT || op == TC_OP_GTE) {
    int cmp = 0;
    if (value_text_compare(a, b, &cmp)) {
      int ok = 0;
      switch (op) {
        case TC_OP_LT: ok = cmp < 0; break;
        case TC_OP_LTE: ok = cmp <= 0; break;
        case TC_OP_GT: ok = cmp > 0; break;
        case TC_OP_GTE: ok = cmp >= 0; break;
      }
      return push(vm, tc_box_wvalue(ok ? W_TRUE : W_FALSE), err);
    }
    if ((value_is_int(a) && tc_kind(b) == TC_VAL_STRING) ||
        (tc_kind(a) == TC_VAL_STRING && value_is_int(b))) {
      const char *s = (tc_kind(a) == TC_VAL_STRING) ? tc_str_bytes_only(a) : tc_str_bytes_only(b);
      // Skip leading '~' (approx-number marker — e.g. ~0.001)
      while (*s == '~' || *s == '+') s++;
      char *endp = NULL;
      double dnum = strtod(s, &endp);
      if (endp && endp != s) {
        double da = value_is_int(a) ? (double)value_as_int(a) : dnum;
        double db = value_is_int(b) ? (double)value_as_int(b) : dnum;
        int ok = 0;
        switch (op) {
          case TC_OP_LT: ok = da < db; break;
          case TC_OP_LTE: ok = da <= db; break;
          case TC_OP_GT: ok = da > db; break;
          case TC_OP_GTE: ok = da >= db; break;
        }
        return push(vm, tc_box_wvalue(ok ? W_TRUE : W_FALSE), err);
      }
    }
  }
  if (!value_is_int(a) || !value_is_int(b)) {
    size_t fn_len = 0;
    const char *fn_name = current_function_name(vm, vm->ip > 0 ? vm->ip - 1 : vm->ip, &fn_len);
    tc_error_set(err, "operator %u expects integer operands left=%s right=%s fn=%.*s ip=%zu",
                 op, value_type_name(a), value_type_name(b), (int)fn_len, fn_name, vm->ip > 0 ? vm->ip - 1 : vm->ip);
    return 0;
  }

  int64_t av = value_as_int(a);
  int64_t bv = value_as_int(b);
  int64_t iv = 0;
  TcValue out = tc_box_nil();

  switch (op) {
    case TC_OP_ADD: iv = wrap_add(av, bv); out = int_value(iv); break;
    case TC_OP_SUB: iv = wrap_sub(av, bv); out = int_value(iv); break;
    case TC_OP_MUL: iv = wrap_mul(av, bv); out = int_value(iv); break;
    case TC_OP_MOD:
      if (bv == 0) {
        tc_error_set(err, "modulo by zero");
        return 0;
      }
      iv = av % bv;
      out = int_value(iv);
      break;
    case TC_OP_BIT_AND: iv = av & bv; out = int_value(iv); break;
    case TC_OP_BIT_OR: iv = av | bv; out = int_value(iv); break;
    case TC_OP_BIT_XOR: iv = av ^ bv; out = int_value(iv); break;
    case TC_OP_SHL: iv = wrap_shl(av, bv); out = int_value(iv); break;
    case TC_OP_SHR: iv = av >> bv; out = int_value(iv); break;
    case TC_OP_POW:
      iv = 1;
      if (bv < 0) {
        tc_error_set(err, "integer exponent must be non-negative");
        return 0;
      }
      for (int64_t i = 0; i < bv; i++) iv = wrap_mul(iv, av);
      out = int_value(iv);
      break;
    case TC_OP_DIV:
      if (bv == 0) {
        tc_error_set(err, "division by zero");
        return 0;
      }
      iv = av / bv;
      out = int_value(iv);
      break;
    case TC_OP_EQ: out = tc_box_wvalue(av == bv ? W_TRUE : W_FALSE); break;
    case TC_OP_NEQ: out = tc_box_wvalue(av != bv ? W_TRUE : W_FALSE); break;
    case TC_OP_LT: out = tc_box_wvalue(av < bv ? W_TRUE : W_FALSE); break;
    case TC_OP_LTE: out = tc_box_wvalue(av <= bv ? W_TRUE : W_FALSE); break;
    case TC_OP_GT: out = tc_box_wvalue(av > bv ? W_TRUE : W_FALSE); break;
    case TC_OP_GTE: out = tc_box_wvalue(av >= bv ? W_TRUE : W_FALSE); break;
    default:
      tc_error_set(err, "unknown integer operator");
      return 0;
  }

  return push(vm, out, err);
}

void tc_value_print(TcValue value, FILE *out) {
  switch (tc_kind(value)) {
    case TC_VAL_NIL:
      fputs("nil", out);
      break;
    case TC_VAL_STRING:
      fwrite(tc_str_bytes_only(value), 1, tc_str_len(value), out);
      break;
    case TC_VAL_SYMBOL:
      fwrite(tc_str_bytes_only(value), 1, tc_str_len(value), out);
      break;
    case TC_VAL_ARRAY:
      fprintf(out, "[%zu item%s]", (size_t)(tc_as_array(value) ? tc_as_array(value)->size : 0), tc_as_array(value) && tc_as_array(value)->size == 1 ? "" : "s");
      break;
    case TC_VAL_HASH:
      fprintf(out, "{%zu pair%s}", (size_t)(tc_as_hash(value) ? tc_as_hash(value)->count : 0), tc_as_hash(value) && tc_as_hash(value)->count == 1 ? "" : "s");
      break;
    case TC_VAL_OBJECT:
      if (tc_as_object(value)) fprintf(out, "#<%.*s>", (int)tc_as_object(value)->class_name_len, tc_as_object(value)->class_name);
      else fputs("#<Object>", out);
      break;
    case TC_VAL_AST:
      tc_ast_print(*tc_as_ast_ptr(&value), out);
      break;
    case TC_VAL_WVALUE:
      if (tc_as_wvalue(value) == W_NIL) fputs("nil", out);
      else if (tc_as_wvalue(value) == W_TRUE) fputs("true", out);
      else if (tc_as_wvalue(value) == W_FALSE) fputs("false", out);
      else if (w_is_int(tc_as_wvalue(value))) fprintf(out, "%lld", (long long)w_as_int(tc_as_wvalue(value)));
      else fprintf(out, "0x%016llx", (unsigned long long)tc_as_wvalue(value));
      break;
    case TC_VAL_INT:
      fprintf(out, "%lld", (long long)tc_as_int(value));
      break;
  }
}

int tc_vm_run_args_status(const TcChunk *chunk, int argc, char **argv, TcValue *result,
                          int *process_status, TcError *err) {
  if (process_status) *process_status = 0;
  if (!builtin_names_ready && !intern_builtin_names(err)) return 0;
  TcVm vm;
  memset(&vm, 0, sizeof(vm));
  vm.chunk = chunk;
  vm.fast_parse_enabled = (uint8_t)tc_c_fast_parse_enabled();
  vm.locals = (TcValue *)calloc(chunk->local_count ? chunk->local_count : 1, sizeof(TcValue));
  if (!vm.locals) {
    tc_error_set(err, "local allocation failed");
    return 0;
  }
  vm.argv = runtime_argv_new(argc, argv, err);
  if (!vm.argv) {
    free(vm.saved_locals_pool);
            free(vm.locals);
    return 0;
  }
  // Derive the packed frame width here instead of trusting finalization:
  // tc_vm_run_args is public and must remain safe for an unfinalized chunk.
  // Any unanalyzed function needs room for the conservative full copy.
  vm.saved_locals_stride = 0;
  for (size_t i = 0; i < chunk->function_count; i++) {
    const TcFunction *fn = &chunk->functions[i];
    if (!fn->touched_slots_analyzed) {
      vm.saved_locals_stride = chunk->local_count;
      break;
    }
    if (fn->touched_slot_count > vm.saved_locals_stride) {
      vm.saved_locals_stride = fn->touched_slot_count;
    }
  }
  size_t pool_slots = vm.saved_locals_stride ? vm.saved_locals_stride : 1;
  vm.saved_locals_pool = (TcValue *)calloc(2048 * pool_slots, sizeof(TcValue));
  if (!vm.saved_locals_pool) {
    free(vm.saved_locals_pool);
            free(vm.locals);
    runtime_array_free(vm.argv);
    tc_error_set(err, "save-pool allocation failed");
    return 0;
  }

  int wire_kind_symbols_slot = find_local_slot(chunk, "wire_kind_symbols", 17);
  int wire_kind_ids_slot = find_local_slot(chunk, "wire_kind_ids", 13);
  int slab_child_offsets_slot = find_local_slot(chunk, "slab_child_offsets_table", 24);
  int slab_child_keys_slot = find_local_slot(chunk, "slab_child_keys_table", 21);
  int kind_id_table_slot = find_local_slot(chunk, "kind_id_table", 13);

  // Threaded dispatch (computed goto). Each handler ends with NEXT()
  // which dispatches the next instruction directly via a label table —
  // no centralized switch, so each handler gets its own branch-predictor
  // entry. Drops one indirect-branch mispredict per opcode on the hot
  // path of CONST → LOAD_LOCAL → ADD-ish patterns.
  static const void *const targets[256] = {
    [TC_OP_CONST]         = &&L_CONST,
    [TC_OP_LOAD_LOCAL]    = &&L_LOAD_LOCAL,
    [TC_OP_STORE_LOCAL]   = &&L_STORE_LOCAL,
    [TC_OP_ADD]           = &&L_ARITH,
    [TC_OP_SUB]           = &&L_ARITH,
    [TC_OP_MUL]           = &&L_ARITH,
    [TC_OP_DIV]           = &&L_ARITH,
    [TC_OP_EQ]            = &&L_EQ,
    [TC_OP_NEQ]           = &&L_NEQ,
    [TC_OP_LT]            = &&L_ARITH,
    [TC_OP_LTE]           = &&L_ARITH,
    [TC_OP_GT]            = &&L_ARITH,
    [TC_OP_GTE]           = &&L_ARITH,
    [TC_OP_MOD]           = &&L_ARITH,
    [TC_OP_BIT_AND]       = &&L_ARITH,
    [TC_OP_BIT_OR]        = &&L_ARITH,
    [TC_OP_BIT_XOR]       = &&L_ARITH,
    [TC_OP_SHL]           = &&L_ARITH,
    [TC_OP_SHR]           = &&L_ARITH,
    [TC_OP_POW]           = &&L_ARITH,
    [TC_OP_PRINT]         = &&L_PRINT,
    [TC_OP_POP]           = &&L_POP,
    [TC_OP_JUMP]          = &&L_JUMP,
    [TC_OP_JUMP_IF_FALSE] = &&L_JUMP_IF_FALSE,
    [TC_OP_AND_JUMP]      = &&L_AND_JUMP,
    [TC_OP_OR_JUMP]       = &&L_OR_JUMP,
    [TC_OP_CALL]          = &&L_CALL,
    [TC_OP_CALL_DISCARD]  = &&L_CALL_DISCARD,
    [TC_OP_ARRAY]         = &&L_ARRAY,
    [TC_OP_HASH]          = &&L_HASH,
    [TC_OP_RETURN]        = &&L_RETURN,
    [TC_OP_EQ_CONST_BR]   = &&L_EQ_CONST_BR,
    [TC_OP_NOP]           = &&L_NOP,
    [TC_OP_CASE_SYM_LINEAR] = &&L_CASE_SYM_LINEAR,
    [TC_OP_INDEX]         = &&L_INDEX,
    [TC_OP_SIZE_OF]       = &&L_SIZE_OF,
    [TC_OP_INDEX_LL]      = &&L_INDEX_LL,
    [TC_OP_SIZE_OF_LOCAL] = &&L_SIZE_OF_LOCAL,
    [TC_OP_LOAD_EQ_CONST_BR] = &&L_LOAD_EQ_CONST_BR,
    [TC_OP_IVAR_GET]      = &&L_IVAR_GET,
    [TC_OP_IVAR_SET]      = &&L_IVAR_SET,
    [TC_OP_CVAR_GET]      = &&L_CVAR_GET,
    [TC_OP_CVAR_SET]      = &&L_CVAR_SET,
    [TC_OP_TYPED_ARRAY]   = &&L_TYPED_ARRAY,
    [TC_OP_CASE_MATCH]    = &&L_CASE_MATCH,
    [TC_OP_TYPE_OF]               = &&L_TYPE_OF,
    [TC_OP_AST_KIND]              = &&L_AST_KIND,
    [TC_OP_AST_GET]               = &&L_AST_GET,
    [TC_OP_AST_SET]               = &&L_AST_SET,
    [TC_OP_IS_AST_NODE]           = &&L_IS_AST_NODE,
    [TC_OP_IS_AST_NODE_FULL]      = &&L_IS_AST_NODE_FULL,
    [TC_OP_NODE_IS]               = &&L_NODE_IS,
    [TC_OP_NODE_KIND]             = &&L_NODE_KIND,
    [TC_OP_NODE_OFFSET]           = &&L_NODE_OFFSET,
    [TC_OP_NODE_FIELD_LOAD]       = &&L_NODE_FIELD_LOAD,
    [TC_OP_NODE_FIELD_STORE]      = &&L_NODE_FIELD_STORE,
    [TC_OP_NODE_INTERN_STR]       = &&L_NODE_INTERN_STR,
    [TC_OP_NODE_KIND_SYM]         = &&L_NODE_KIND_SYM,
    [TC_OP_WIRE_ALLOC]            = &&L_WIRE_ALLOC,
    [TC_OP_WIRE_ALLOC_RESERVE]    = &&L_WIRE_ALLOC_RESERVE,
    [TC_OP_WIRE_FIELD_STORE_AT]   = &&L_WIRE_FIELD_STORE_AT,
    [TC_OP_WIRE_FIELD_LOAD]       = &&L_WIRE_FIELD_LOAD,
    [TC_OP_WIRE_FIELD_LOAD_NIL]   = &&L_WIRE_FIELD_LOAD_NIL,
    [TC_OP_WIRE_FIELD_STORE]      = &&L_WIRE_FIELD_STORE,
    [TC_OP_WIRE_FIELD_COUNT]      = &&L_WIRE_FIELD_COUNT,
    [TC_OP_WIRE_FIELD_SYM_AT]     = &&L_WIRE_FIELD_SYM_AT,
    [TC_OP_WIRE_FIELD_VAL_AT]     = &&L_WIRE_FIELD_VAL_AT,
    [TC_OP_WIRE_KIND]             = &&L_WIRE_KIND,
    [TC_OP_WIRE_IS]               = &&L_WIRE_IS,
    [TC_OP_NUMERIC_TO_I64]        = &&L_NUMERIC_TO_I64,
    [TC_OP_IN_SYM_TABLE]          = &&L_IN_SYM_TABLE,
    [TC_OP_WIRE_KIND_SYM]         = &&L_WIRE_KIND_SYM,
    [TC_OP_WIRE_SCHEMA_KIND_SYM]  = &&L_WIRE_SCHEMA_KIND_SYM,
    [TC_OP_WIRE_KIND_ID]          = &&L_WIRE_KIND_ID,
    [TC_OP_WIRE_SEQ_SIZE]         = &&L_WIRE_SEQ_SIZE,
    [TC_OP_WIRE_SEQ_GET]          = &&L_WIRE_SEQ_GET,
    [TC_OP_WIRE_SEQ_SET]          = &&L_WIRE_SEQ_SET,
    [TC_OP_WIRE_SEQ_FROM_ARR]     = &&L_WIRE_SEQ_FROM_ARR,
    [TC_OP_AST_CHILDREN]          = &&L_AST_CHILDREN,
    [TC_OP_PARSER_TOK_TYPE]       = &&L_PARSER_TOK_TYPE,
    [TC_OP_PARSER_TOK_OFF]        = &&L_PARSER_TOK_OFF,
    [TC_OP_PARSER_TOK_LEN]        = &&L_PARSER_TOK_LEN,
    [TC_OP_CURRENT_BLOCK]         = &&L_CURRENT_BLOCK,
    [TC_OP_NEXT_TEMP]             = &&L_NEXT_TEMP,
    [TC_OP_TYPED_VALUE]           = &&L_TYPED_VALUE,
    [TC_OP_NORM_TEMP]             = &&L_NORM_TEMP,
    [TC_OP_IS_I64_TYPE]           = &&L_IS_I64_TYPE,
    [TC_OP_IS_U64_TYPE]           = &&L_IS_U64_TYPE,
    [TC_OP_IS_I128_TYPE]          = &&L_IS_I128_TYPE,
    [TC_OP_IS_U128_TYPE]          = &&L_IS_U128_TYPE,
    [TC_OP_IS_MACHINE_INT_TYPE]   = &&L_IS_MACHINE_INT_TYPE,
    [TC_OP_IS_MACHINE_INT128_TYPE]= &&L_IS_MACHINE_INT128_TYPE,
    [TC_OP_IS_MACHINE_INT64_TYPE] = &&L_IS_MACHINE_INT64_TYPE,
    [TC_OP_STRING_FIRST_BYTE]     = &&L_STRING_FIRST_BYTE,
    [TC_OP_WIRE_TEMP_OPERANDS]    = &&L_WIRE_TEMP_OPERANDS,
    [TC_OP_WIRE_PACKED]           = &&L_WIRE_PACKED,
    [TC_OP_WIRE_FUNC_PUSH_INST]   = &&L_WIRE_FUNC_PUSH_INST,
    [TC_OP_WIRE_SLOT_LOAD]        = &&L_WIRE_SLOT_LOAD,
    [TC_OP_DESTRUCTURE]           = &&L_DESTRUCTURE,
  };

  size_t op_ip = 0;
  uint8_t op = 0;
  (void)op_ip; (void)op;
  // GC removed; nothing to pace per opcode any more — dispatch is just
  // read opcode + computed-goto.
  //
  // TOS register cache (write-through). Invariant: tos == vm.stack[vm.sp - 1]
  // whenever vm.sp > 0 at label entry. Tos-aware ops (the inlined hot ones)
  // maintain this themselves and dispatch via NEXT_FAST(); ops that mutate
  // the stack via push/pop helpers leave tos stale and use NEXT(), which
  // refreshes from vm.stack[sp-1] before dispatching. The first NEXT_INIT()
  // skips the refresh because sp == 0 at frame entry.
  register WValue tos = 0;
  (void)tos;
#define NEXT_FAST() do { \
    op_ip = vm.ip; \
    op = chunk->code[vm.ip++]; \
    goto *targets[op]; \
  } while (0)
#define NEXT() do { \
    if (vm.sp > 0) tos = vm.stack[vm.sp - 1]; \
    NEXT_FAST(); \
  } while (0)
#define NEXT_INIT() NEXT_FAST()

  NEXT_INIT();

  {
      // Hot opcodes — inlined push/store and dropped per-op bounds checks.
      // The compiler only emits valid slot/const ids, so the checks were
      // unreachable on conformant bytecode (the stack is sized 1024,
      // bigger than any reachable depth). Together these three opcodes
      // run on ~50% of bootstrap dispatches.
      L_CONST: {
        uint32_t id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        vm.stack[vm.sp++] = (tos = chunk->consts[id]);
        NEXT_FAST();
      }
      L_LOAD_LOCAL: {
        uint32_t id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        vm.stack[vm.sp++] = (tos = vm.locals[id]);
        NEXT_FAST();
      }
      L_STORE_LOCAL: {
        uint32_t id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        vm.locals[id] = tos;
        NEXT_FAST();
      }
      // Inlined EQ/NEQ — int==int and sym==sym (ptr-equal) are the
      // overwhelmingly common cases (16% of bootstrap dispatches).
      // Fall back to the generic int_binary → value_equal path for
      // mixed-kind, AST, hash, etc.
      // Inlined EQ/NEQ.
      // sym==sym is the dominant pattern (75% of bootstrap EQs), almost
      // all from hash-key probes. With const-pool deduping we know
      // every TC_VAL_SYMBOL came from a unique-per-content bytes
      // buffer, so ptr-equality is the WHOLE answer for sym-vs-sym —
      // skip the memcmp fallback even on mismatch. If a runtime path
      // ever creates a non-interned symbol, this would over-report
      // inequality; that case currently doesn't exist (parser AST
      // syms come from const-pool literals).
      L_EQ: {
        TcValue b = tos;
        TcValue a = vm.stack[vm.sp - 2];
        vm.sp--;
        TcValue r;
        // Hot fast paths inlined to skip the value_equal call:
        //   int==int  : 64-bit compare
        //   sym==sym  : ptr equality (interned bytes — see header comment)
        if (tc_kind(a) == TC_VAL_INT && tc_kind(b) == TC_VAL_INT) {
          r = tc_box_wvalue(tc_as_int(a) == tc_as_int(b) ? W_TRUE : W_FALSE);
        } else if (tc_kind(a) == TC_VAL_SYMBOL && tc_kind(b) == TC_VAL_SYMBOL) {
          r = tc_box_wvalue(tc_str_bytes_only(a) == tc_str_bytes_only(b) ? W_TRUE : W_FALSE);
        } else {
          int eq = value_equal(a, b);
          r = tc_box_wvalue(eq ? W_TRUE : W_FALSE);
        }
        vm.stack[vm.sp - 1] = (tos = r);
        NEXT_FAST();
      }
      L_NEQ: {
        TcValue b = tos;
        TcValue a = vm.stack[vm.sp - 2];
        vm.sp--;
        TcValue r;
        if (tc_kind(a) == TC_VAL_INT && tc_kind(b) == TC_VAL_INT) {
          r = tc_box_wvalue(tc_as_int(a) != tc_as_int(b) ? W_TRUE : W_FALSE);
        } else if (tc_kind(a) == TC_VAL_SYMBOL && tc_kind(b) == TC_VAL_SYMBOL) {
          r = tc_box_wvalue(tc_str_bytes_only(a) != tc_str_bytes_only(b) ? W_TRUE : W_FALSE);
        } else {
          int eq = value_equal(a, b);
          r = tc_box_wvalue(eq ? W_FALSE : W_TRUE);
        }
        vm.stack[vm.sp - 1] = (tos = r);
        NEXT_FAST();
      }
      // Fused CONST id ; EQ ; JUMP_IF_FALSE target. Pops the comparand
      // (the case scrutinee), compares to the const, falls through on
      // match or jumps on mismatch. Replaces three opcodes / three
      // dispatches with one. Skips the intermediate push-of-true/false
      // and re-pop entirely. ~25% of stage-1 dispatches were this triple
      // (case-arm sym-dispatch in lower_*/parse_*).
      L_EQ_CONST_BR: {
        // Operand layout: [u32 const_id][u32 target][NOP][NOP].
        // The two trailing NOP bytes are padding so that the rewrite
        // leaves chunk-relative byte offsets stable for absolute jump
        // targets. Both fall-through and mismatch paths land past
        // them — no NOP dispatches.
        uint32_t cid = read_u32_at(&chunk->code[vm.ip]);
        uint32_t target = read_u32_at(&chunk->code[vm.ip + 4]);
        vm.ip += 10;  // skip operands + 2 NOP padding bytes
        TcValue a = tos;
        vm.sp--;
        TcValue b = chunk->consts[cid];
        int eq;
        if (tc_kind(a) == TC_VAL_INT && tc_kind(b) == TC_VAL_INT) eq = (tc_as_int(a) == tc_as_int(b));
        else if (tc_kind(a) == TC_VAL_SYMBOL && tc_kind(b) == TC_VAL_SYMBOL) eq = (tc_str_bytes_only(a) == tc_str_bytes_only(b));
        else eq = value_equal(a, b);
        if (!eq) vm.ip = target;
        NEXT();  // pop-only — refresh tos from new top
      }
      L_NOP:
        NEXT_FAST();  // no stack mutation
      L_TYPE_OF: {
        TcValue out;
        if (!tc_type_of_value(tos, &out, err)) goto cleanup_fail;
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_AST_KIND: {
        vm.stack[vm.sp - 1] = (tos = tc_ast_kind(tos));
        NEXT_FAST();
      }
      L_AST_GET: {
        TcValue sym = tos;
        TcValue node = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = tc_ast_get(node, sym));
        NEXT_FAST();
      }
      L_AST_SET: {
        TcValue val = tos;
        TcValue sym = vm.stack[vm.sp - 2];
        TcValue node = vm.stack[vm.sp - 3];
        vm.sp -= 2;
        TcValue out;
        if (!tc_ast_set(node, sym, val, &out, err)) goto cleanup_fail;
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_IS_AST_NODE: {
        vm.stack[vm.sp - 1] = (tos = tc_is_ast_node(tos) ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_AST_NODE_FULL: {
        TcValue node_sym = tos;
        TcValue x = vm.stack[vm.sp - 2];
        vm.sp--;
        int r = 0;
        if (x != W_NIL) {
          if (w_is_node(x)) {
            r = 1;
          } else if (tc_kind(x) == TC_VAL_HASH) {
            TcRuntimeHash *h = tc_as_hash(x);
            if (h) {
              if (node_sym == SYM_NODE) {
                r = (h->flags & TC_HASH_FLAG_HAS_NODE) != 0;
              } else {
                r = hash_get_value(h, node_sym) != W_NIL;
              }
            }
          }
        }
        vm.stack[vm.sp - 1] = (tos = int_value(r));
        NEXT_FAST();
      }
      L_NODE_IS: {
        vm.stack[vm.sp - 1] = (tos = int_value(w_is_node(tos) ? 1 : 0));
        NEXT_FAST();
      }
      L_NODE_KIND: {
        vm.stack[vm.sp - 1] = (tos = int_value((int64_t)w_node_kind(tos)));
        NEXT_FAST();
      }
      L_NODE_OFFSET: {
        vm.stack[vm.sp - 1] = (tos = int_value((int64_t)w_node_offset(tos)));
        NEXT_FAST();
      }
      L_NODE_FIELD_LOAD: {
        int64_t off = value_is_int(tos) ? value_as_int(tos) : 0;
        WValue wnode = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_node_field_load(wnode, off));
        NEXT_FAST();
      }
      L_NODE_FIELD_STORE: {
        WValue val = tos;
        int64_t off = value_is_int(vm.stack[vm.sp - 2]) ? value_as_int(vm.stack[vm.sp - 2]) : 0;
        WValue wnode = vm.stack[vm.sp - 3];
        vm.sp -= 2;
        w_node_field_store(wnode, off, val);
        vm.stack[vm.sp - 1] = (tos = W_NIL);
        NEXT_FAST();
      }
      L_NODE_INTERN_STR: {
        uint64_t sv = w_ast_intern_value_of((uint64_t)tos);
        vm.stack[vm.sp - 1] = (tos = sv != 0 ? (TcValue)sv : W_NIL);
        NEXT_FAST();
      }
      L_NODE_KIND_SYM: {
        TcValue table = tos;
        WValue node = vm.stack[vm.sp - 2];
        vm.sp--;
        (void)table;
        vm.stack[vm.sp - 1] = (tos = tc_packed_node_kind(node));
        NEXT_FAST();
      }
      L_WIRE_ALLOC: {
        int64_t fields = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        TcValue k_v = vm.stack[vm.sp - 2];
        int64_t kind = value_is_int(k_v) ? value_as_int(k_v) : (int64_t)k_v;
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_wire_alloc(kind, fields));
        NEXT_FAST();
      }
      L_WIRE_ALLOC_RESERVE: {
        int64_t spare = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        TcValue f_v = vm.stack[vm.sp - 2];
        TcValue k_v = vm.stack[vm.sp - 3];
        int64_t fields = value_is_int(f_v) ? value_as_int(f_v) : (int64_t)f_v;
        int64_t kind = value_is_int(k_v) ? value_as_int(k_v) : (int64_t)k_v;
        vm.sp -= 2;
        vm.stack[vm.sp - 1] = (tos = w_wire_alloc_reserve(kind, fields, spare));
        NEXT_FAST();
      }
      L_WIRE_FIELD_STORE_AT: {
        WValue val = tos;
        WValue sym = vm.stack[vm.sp - 2];
        TcValue idx_v = vm.stack[vm.sp - 3];
        WValue wire = vm.stack[vm.sp - 4];
        int64_t idx = value_is_int(idx_v) ? value_as_int(idx_v) : (int64_t)idx_v;
        vm.sp -= 3;
        vm.stack[vm.sp - 1] = (tos = w_wire_field_store_at(wire, idx, sym, val));
        NEXT_FAST();
      }
      L_WIRE_FIELD_LOAD: {
        WValue sym = tos;
        WValue wire = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_wire_field_load(wire, sym));
        NEXT_FAST();
      }
      L_WIRE_FIELD_LOAD_NIL: {
        WValue sym = tos;
        WValue wire = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_wire_field_load_nil(wire, sym));
        NEXT_FAST();
      }
      L_WIRE_FIELD_STORE: {
        WValue val = tos;
        WValue sym = vm.stack[vm.sp - 2];
        WValue wire = vm.stack[vm.sp - 3];
        vm.sp -= 2;
        vm.stack[vm.sp - 1] = (tos = w_wire_field_store(wire, sym, val));
        NEXT_FAST();
      }
      L_WIRE_FIELD_COUNT: {
        vm.stack[vm.sp - 1] = (tos = int_value(w_wire_field_count(tos)));
        NEXT_FAST();
      }
      L_WIRE_FIELD_SYM_AT: {
        int64_t idx = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        WValue wire = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_wire_field_symbol_at(wire, idx));
        NEXT_FAST();
      }
      L_WIRE_FIELD_VAL_AT: {
        int64_t idx = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        WValue wire = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_wire_field_value_at(wire, idx));
        NEXT_FAST();
      }
      L_WIRE_KIND: {
        vm.stack[vm.sp - 1] = (tos = int_value(w_wire_kind_extern(tos)));
        NEXT_FAST();
      }
      L_WIRE_IS: {
        vm.stack[vm.sp - 1] = (tos = int_value(w_is_wire_extern(tos)));
        NEXT_FAST();
      }
      L_NUMERIC_TO_I64: {
        int64_t raw = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        vm.stack[vm.sp - 1] = (tos = int_value(raw));
        NEXT_FAST();
      }
      L_IN_SYM_TABLE: {
        uint32_t tid = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        const TcCaseTable *table = &chunk->case_tables[tid];
        TcValue subject = tos;
        int matched = 0;
        if (tc_kind(subject) == TC_VAL_SYMBOL) {
          const char *bytes = tc_str_bytes_only(subject);
          if (table->hash_keys) {
            uint32_t slot = (uint32_t)(((uintptr_t)bytes >> 3) * 2654435761u) & table->hash_mask;
            while (table->hash_keys[slot]) {
              if (table->hash_keys[slot] == bytes) {
                matched = 1;
                break;
              }
              slot = (slot + 1u) & table->hash_mask;
            }
          } else {
            for (uint32_t i = 0; i < table->count; i++) {
              if (table->keys[i] == bytes) {
                matched = 1;
                break;
              }
            }
          }
        }
        vm.stack[vm.sp - 1] = (tos = matched ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_WIRE_KIND_SYM: {
        TcValue inst = tos;
        int64_t id = w_wire_kind_extern(inst);
        TcValue out = W_NIL;
        if (id > 0 && wire_kind_symbols_slot >= 0) {
          TcValue syms_v = vm.locals[wire_kind_symbols_slot];
          if (tc_kind(syms_v) == TC_VAL_ARRAY && tc_as_array(syms_v) &&
              id < tc_as_array(syms_v)->size) {
            out = tc_as_array(syms_v)->slots[id];
          }
        } else if (id == 0) {
          if (w_is_wire(inst)) {
            out = w_wire_field_load_nil(inst, SYM_OP);
          } else if (tc_kind(inst) == TC_VAL_HASH && tc_as_hash(inst)) {
            out = hash_get_value(tc_as_hash(inst), SYM_OP);
          }
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_WIRE_SCHEMA_KIND_SYM: {
        int64_t id = value_is_int(tos) ? value_as_int(tos) : 0;
        TcValue out = W_NIL;
        if (id > 0 && wire_kind_symbols_slot >= 0) {
          TcValue syms_v = vm.locals[wire_kind_symbols_slot];
          if (tc_kind(syms_v) == TC_VAL_ARRAY && tc_as_array(syms_v) &&
              id < tc_as_array(syms_v)->size) {
            out = tc_as_array(syms_v)->slots[id];
          }
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_WIRE_KIND_ID: {
        TcValue op_sym = tos;
        TcValue out = W_NIL;
        if (wire_kind_ids_slot >= 0 && tc_kind(vm.locals[wire_kind_ids_slot]) == TC_VAL_HASH &&
            tc_as_hash(vm.locals[wire_kind_ids_slot])) {
          TcRuntimeHash *ids = tc_as_hash(vm.locals[wire_kind_ids_slot]);
          if (ids->count == 0 && wire_kind_symbols_slot >= 0 &&
              tc_kind(vm.locals[wire_kind_symbols_slot]) == TC_VAL_ARRAY &&
              tc_as_array(vm.locals[wire_kind_symbols_slot])) {
            TcRuntimeArray *syms = tc_as_array(vm.locals[wire_kind_symbols_slot]);
            for (int32_t i = 1; i < syms->size; i++) {
              if (!hash_set_value(ids, syms->slots[i], int_value(i), err)) goto cleanup_fail;
            }
          }
          out = hash_get_value(ids, op_sym);
        }
        if (out == W_NIL) {
          tc_error_set(err, "WIRE opcode is missing from wire_schema.w");
          goto cleanup_fail;
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_WIRE_SEQ_SIZE: {
        TcValue v = tos;
        int64_t sz = 0;
        if (v != W_NIL) {
          if (!w_is_wire_sequence(v)) {
            tc_error_set(err, "w_wire_sequence_size expects a WIRE sequence");
            goto cleanup_fail;
          }
          sz = w_wire_sequence_size(v);
        }
        vm.stack[vm.sp - 1] = (tos = int_value(sz));
        NEXT_FAST();
      }
      L_WIRE_SEQ_GET: {
        int64_t idx = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        WValue seq = vm.stack[vm.sp - 2];
        vm.sp--;
        vm.stack[vm.sp - 1] = (tos = w_wire_sequence_get(seq, idx));
        NEXT_FAST();
      }
      L_WIRE_SEQ_SET: {
        WValue item = tos;
        TcValue idx_v = vm.stack[vm.sp - 2];
        WValue seq = vm.stack[vm.sp - 3];
        int64_t idx = value_is_int(idx_v) ? value_as_int(idx_v) : (int64_t)idx_v;
        vm.sp -= 2;
        vm.stack[vm.sp - 1] = (tos = w_wire_sequence_set(seq, idx, item));
        NEXT_FAST();
      }
      L_WIRE_SEQ_FROM_ARR: {
        TcValue v = tos;
        TcValue out = W_NIL;
        if (v == W_NIL) {
          out = W_NIL;
        } else if (w_is_wire_sequence(v)) {
          out = v;
        } else if (tc_kind(v) == TC_VAL_ARRAY && tc_as_array(v)) {
          TcRuntimeArray *arr = tc_as_array(v);
          out = w_wire_sequence_alloc(arr->size);
          for (int32_t i = 0; i < arr->size; i++) {
            w_wire_sequence_set(out, i, arr->slots[i]);
          }
        } else {
          tc_error_set(err, "w_wire_sequence_from_array expects an Array");
          goto cleanup_fail;
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_AST_CHILDREN: {
        TcValue node = tos;
        TcRuntimeArray *offsets_tbl = (slab_child_offsets_slot >= 0 &&
            tc_kind(vm.locals[slab_child_offsets_slot]) == TC_VAL_ARRAY)
            ? tc_as_array(vm.locals[slab_child_offsets_slot]) : NULL;
        TcValue empty_arr = (offsets_tbl && offsets_tbl->size > 15)
            ? offsets_tbl->slots[15] : W_NIL;
        if (node == W_NIL || !offsets_tbl) {
          if (empty_arr == W_NIL) {
            TcRuntimeArray *a = runtime_array_new(0, err);
            if (!a) goto cleanup_fail;
            empty_arr = tc_box_array(a);
          }
          vm.stack[vm.sp - 1] = (tos = empty_arr);
          NEXT_FAST();
        }
        int packed = w_is_node(node);
        int64_t kid = -1;
        if (packed) {
          kid = (int64_t)w_node_kind(node);
        } else {
          TcValue k = tc_ast_kind(node);
          if (k != W_NIL && kind_id_table_slot >= 0 &&
              tc_kind(vm.locals[kind_id_table_slot]) == TC_VAL_HASH &&
              tc_as_hash(vm.locals[kind_id_table_slot])) {
            TcValue kv = hash_get_value(tc_as_hash(vm.locals[kind_id_table_slot]), k);
            if (value_is_int(kv)) kid = value_as_int(kv);
          }
        }
        if (kid < 1 || kid > (int64_t)W_AST_KIND_MAX || kid >= offsets_tbl->size) {
          vm.stack[vm.sp - 1] = (tos = empty_arr);
          NEXT_FAST();
        }
        TcValue offsets_v = offsets_tbl->slots[kid];
        if (tc_kind(offsets_v) != TC_VAL_ARRAY || !tc_as_array(offsets_v)) {
          vm.stack[vm.sp - 1] = (tos = empty_arr);
          NEXT_FAST();
        }
        TcRuntimeArray *offsets = tc_as_array(offsets_v);
        int32_t n_off = offsets->size;
        if (n_off == 0) {
          vm.stack[vm.sp - 1] = (tos = offsets_v);
          NEXT_FAST();
        }
        TcRuntimeArray *out = NULL;
        if (packed) {
          for (int32_t i = 0; i < n_off; i++) {
            int64_t off = value_as_int(offsets->slots[i]);
            TcValue v = w_node_field_load(node, off);
            if (v != W_NIL) {
              if (tc_is_ast_node(v)) {
                if (!out) {
                  out = runtime_array_new(0, err);
                  if (!out) goto cleanup_fail;
                }
                if (!runtime_array_ensure_cap(out, (size_t)out->size + 1, err)) goto cleanup_fail;
                out->slots[out->size++] = v;
              } else if (tc_kind(v) == TC_VAL_ARRAY && tc_as_array(v)) {
                TcRuntimeArray *va = tc_as_array(v);
                for (int32_t j = 0; j < va->size; j++) {
                  TcValue elt = va->slots[j];
                  if (tc_is_ast_node(elt)) {
                    if (!out) {
                      out = runtime_array_new((size_t)va->size, err);
                      if (!out) goto cleanup_fail;
                      out->size = 0;
                    }
                    if (!runtime_array_ensure_cap(out, (size_t)out->size + 1, err)) goto cleanup_fail;
                    out->slots[out->size++] = elt;
                  }
                }
              }
            }
          }
        } else if (tc_kind(node) == TC_VAL_HASH && tc_as_hash(node) && slab_child_keys_slot >= 0 &&
                   tc_kind(vm.locals[slab_child_keys_slot]) == TC_VAL_ARRAY &&
                   tc_as_array(vm.locals[slab_child_keys_slot])) {
          TcRuntimeHash *nh = tc_as_hash(node);
          TcRuntimeArray *keys_tbl = tc_as_array(vm.locals[slab_child_keys_slot]);
          if (kid < keys_tbl->size && tc_kind(keys_tbl->slots[kid]) == TC_VAL_ARRAY &&
              tc_as_array(keys_tbl->slots[kid])) {
            TcRuntimeArray *keys = tc_as_array(keys_tbl->slots[kid]);
            for (int32_t i = 0; i < n_off && i < keys->size; i++) {
              TcValue v = hash_get_value(nh, keys->slots[i]);
              if (v != W_NIL) {
                if (tc_is_ast_node(v)) {
                  if (!out) {
                    out = runtime_array_new(0, err);
                    if (!out) goto cleanup_fail;
                  }
                  if (!runtime_array_ensure_cap(out, (size_t)out->size + 1, err)) goto cleanup_fail;
                  out->slots[out->size++] = v;
                } else if (tc_kind(v) == TC_VAL_ARRAY && tc_as_array(v)) {
                  TcRuntimeArray *va = tc_as_array(v);
                  for (int32_t j = 0; j < va->size; j++) {
                    TcValue elt = va->slots[j];
                    if (tc_is_ast_node(elt)) {
                      if (!out) {
                        out = runtime_array_new((size_t)va->size, err);
                        if (!out) goto cleanup_fail;
                        out->size = 0;
                      }
                      if (!runtime_array_ensure_cap(out, (size_t)out->size + 1, err)) goto cleanup_fail;
                      out->slots[out->size++] = elt;
                    }
                  }
                }
              }
            }
          }
        }
        vm.stack[vm.sp - 1] = (tos = out ? tc_box_array(out) : empty_arr);
        NEXT_FAST();
      }
      L_PARSER_TOK_TYPE: {
        int64_t raw = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        vm.stack[vm.sp - 1] = (tos = int_value((raw >> 38) & 0xFF));
        NEXT_FAST();
      }
      L_PARSER_TOK_OFF: {
        int64_t raw = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        vm.stack[vm.sp - 1] = (tos = int_value((raw >> 2) & 0xFFFFFF));
        NEXT_FAST();
      }
      L_PARSER_TOK_LEN: {
        int64_t raw = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        vm.stack[vm.sp - 1] = (tos = int_value((raw >> 26) & 0xFFF));
        NEXT_FAST();
      }
      L_CURRENT_BLOCK: {
        TcValue f = tos;
        TcValue blocks_v = W_NIL;
        if (w_is_wire(f)) {
          blocks_v = w_wire_field_load(f, SYM_BLOCKS);
        } else if (tc_kind(f) == TC_VAL_HASH && tc_as_hash(f)) {
          blocks_v = hash_get_value(tc_as_hash(f), SYM_BLOCKS);
        }
        TcValue out = W_NIL;
        if (tc_kind(blocks_v) == TC_VAL_ARRAY && tc_as_array(blocks_v) &&
            tc_as_array(blocks_v)->size > 0) {
          TcRuntimeArray *arr = tc_as_array(blocks_v);
          out = arr->slots[arr->size - 1];
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_NEXT_TEMP: {
        TcValue f = tos;
        int64_t n = 0;
        if (w_is_wire(f)) {
          TcValue nv = w_wire_field_load(f, SYM_NEXT_TEMP);
          n = value_is_int(nv) ? value_as_int(nv) : 0;
          w_wire_field_store(f, SYM_NEXT_TEMP, int_value(n + 1));
        } else if (tc_kind(f) == TC_VAL_HASH && tc_as_hash(f)) {
          TcValue nv = hash_get_value(tc_as_hash(f), SYM_NEXT_TEMP);
          n = value_is_int(nv) ? value_as_int(nv) : 0;
          if (!hash_set_value(tc_as_hash(f), SYM_NEXT_TEMP, int_value(n + 1), err)) goto cleanup_fail;
        }
        TcValue out;
        if (n >= 0 && n < 1024 && g_temp_strs[n] != W_NIL) {
          out = g_temp_strs[n];
        } else {
          char buf[32];
          int len = snprintf(buf, sizeof(buf), "%%t%lld", (long long)n);
          if (!make_string_value(buf, (size_t)len, &out, err)) goto cleanup_fail;
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_TYPED_VALUE: {
        WValue val = tos;
        WValue type_sym = vm.stack[vm.sp - 2];
        vm.sp--;
        WValue handle = w_wire_alloc_reserve(268, 2, 0);
        w_wire_field_store_at(handle, 0, SYM_TYPE, type_sym);
        w_wire_field_store_at(handle, 1, SYM_VALUE, val);
        vm.stack[vm.sp - 1] = (tos = handle);
        NEXT_FAST();
      }
      L_NORM_TEMP: {
        TcValue temp_map = tos;
        TcValue name = vm.stack[vm.sp - 2];
        vm.sp--;
        if (name == W_NIL) {
          vm.stack[vm.sp - 1] = (tos = int_value(-1));
          NEXT_FAST();
        }
        if (tc_kind(name) != TC_VAL_STRING ||
            tc_kind(temp_map) != TC_VAL_ARRAY || !tc_as_array(temp_map) ||
            tc_as_array(temp_map)->size != 3) {
          tc_error_set(err, "w_content_temp_norm received invalid state");
          goto cleanup_fail;
        }
        TcRuntimeArray *state = tc_as_array(temp_map);
        TcRuntimeArray *dense = tc_as_array(state->slots[0]);
        TcRuntimeHash *fallback = tc_as_hash(state->slots[1]);
        int64_t ordinal = content_temp_ordinal(name);
        TcValue out = (ordinal >= 0 && ordinal < dense->size)
                          ? dense->slots[ordinal]
                          : hash_get_value(fallback, name);
        if (out == W_NIL) {
          int64_t next = value_as_int(state->slots[2]);
          out = int_value(next);
          if (ordinal >= 0 && ordinal < dense->size) {
            dense->slots[ordinal] = out;
          } else if (!hash_set_value(fallback, name, out, err)) {
            goto cleanup_fail;
          }
          state->slots[2] = int_value(next + 1);
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_IS_I64_TYPE: {
        int r = (tos == SYM_I64 || tos == SYM_RAW_I64 || tos == SYM_RAW_INT);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_U64_TYPE: {
        int r = (tos == SYM_U64 || tos == SYM_RAW_U64);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_I128_TYPE: {
        int r = (tos == SYM_I128 || tos == SYM_RAW_I128);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_U128_TYPE: {
        int r = (tos == SYM_U128 || tos == SYM_RAW_U128);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_MACHINE_INT128_TYPE: {
        int r = (tos == SYM_I128 || tos == SYM_RAW_I128 || tos == SYM_U128 || tos == SYM_RAW_U128);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_MACHINE_INT64_TYPE: {
        int r = (tos == SYM_I64 || tos == SYM_RAW_I64 || tos == SYM_RAW_INT ||
                 tos == SYM_U64 || tos == SYM_RAW_U64);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_IS_MACHINE_INT_TYPE: {
        int r = (tos == SYM_I64 || tos == SYM_RAW_I64 || tos == SYM_RAW_INT ||
                 tos == SYM_U64 || tos == SYM_RAW_U64 ||
                 tos == SYM_I128 || tos == SYM_RAW_I128 ||
                 tos == SYM_U128 || tos == SYM_RAW_U128);
        vm.stack[vm.sp - 1] = (tos = r ? W_TRUE : W_FALSE);
        NEXT_FAST();
      }
      L_STRING_FIRST_BYTE: {
        int64_t first = -2;
        if (tc_kind(tos) == TC_VAL_STRING) {
          first = tc_str_len(tos) == 0
                      ? -1
                      : (int64_t)(unsigned char)tc_str_bytes_only(tos)[0];
        }
        vm.stack[vm.sp - 1] = (tos = int_value(first));
        NEXT_FAST();
      }
      L_WIRE_TEMP_OPERANDS: {
        TcValue out = W_NIL;
        if (!tc_wire_temp_operands(tos, &out, err)) goto cleanup_fail;
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_WIRE_PACKED: {
        uint32_t n = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        size_t base = vm.sp - ((size_t)n + 1);
        TcValue k_v = vm.stack[base];
        int64_t kind = value_is_int(k_v) ? value_as_int(k_v) : (int64_t)k_v;
        if (kind <= 0 || kind >= W_WIRE_SCHEMA_MAX_KIND ||
            !g_wire_kind_schemas[kind].is_schema ||
            g_wire_kind_schemas[kind].fixed_count != n) {
          tc_error_set(err, "w_wire_packed: invalid kind or field count");
          goto cleanup_fail;
        }
        WValue handle = w_wire_alloc_reserve(
            kind, (int64_t)n,
            g_wire_kind_schemas[kind].extra_cap > 6
                ? (int64_t)g_wire_kind_schemas[kind].extra_cap
                : 6);
        for (uint32_t i = 0; i < n; i++) {
          w_wire_field_store_at(handle, (int64_t)i, g_vm_wire_field_sym[kind][i],
                                vm.stack[base + 1 + i]);
        }
        vm.sp = base + 1;
        vm.stack[base] = (tos = handle);
        NEXT_FAST();
      }
      L_WIRE_FUNC_PUSH_INST: {
        TcValue inst = tos;
        TcValue f = vm.stack[vm.sp - 2];
        vm.sp--;
        TcValue blocks_v = W_NIL;
        if (w_is_wire(f)) {
          blocks_v = w_wire_field_load(f, SYM_BLOCKS);
        } else if (tc_kind(f) == TC_VAL_HASH && tc_as_hash(f)) {
          blocks_v = hash_get_value(tc_as_hash(f), SYM_BLOCKS);
        }
        TcValue out = W_NIL;
        if (tc_kind(blocks_v) == TC_VAL_ARRAY && tc_as_array(blocks_v) &&
            tc_as_array(blocks_v)->size > 0) {
          TcRuntimeArray *ba = tc_as_array(blocks_v);
          TcValue blk = ba->slots[ba->start + ba->size - 1];
          TcValue instrs_v = W_NIL;
          if (w_is_wire(blk)) {
            instrs_v = w_wire_field_load(blk, SYM_INSTRUCTIONS);
          } else if (tc_kind(blk) == TC_VAL_HASH && tc_as_hash(blk)) {
            instrs_v = hash_get_value(tc_as_hash(blk), SYM_INSTRUCTIONS);
          }
          if (tc_kind(instrs_v) == TC_VAL_ARRAY && tc_as_array(instrs_v)) {
            TcRuntimeArray *ia = tc_as_array(instrs_v);
            if (!runtime_array_ensure_cap(ia, (size_t)ia->start + (size_t)ia->size + 1, err)) goto cleanup_fail;
            ia->slots[ia->start + ia->size++] = inst;
            out = instrs_v;
          }
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_WIRE_SLOT_LOAD: {
        int64_t idx = value_is_int(tos) ? value_as_int(tos) : (int64_t)tos;
        WValue wire = vm.stack[vm.sp - 2];
        vm.sp--;
        TcValue out = W_NIL;
        if (w_is_wire(wire) && idx >= 0 && idx < w_wire_field_count(wire)) {
          out = w_wire_field_value_at(wire, idx);
        }
        vm.stack[vm.sp - 1] = (tos = out);
        NEXT_FAST();
      }
      L_IVAR_GET: {
        // self is bound by vm_call_function on every method call into a
        // local slot named "self". The slot index is stable across the
        // chunk (local-name table is shared) so a single per-chunk
        // lookup amortizes; we do the find_local_slot scan inline since
        // it's a short linear walk and IVAR ops aren't on the dispatch
        // hot path.
        uint32_t name_id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        TcValue out = tc_box_nil();
        int self_slot = find_self_slot(chunk);
        if (self_slot >= 0 && tc_kind(vm.locals[self_slot]) == TC_VAL_OBJECT) {
          TcRuntimeObject *self = tc_as_object(vm.locals[self_slot]);
          if (self && self->fields) {
            out = hash_get_value(self->fields, chunk->consts[name_id]);
          }
        }
        vm.stack[vm.sp++] = (tos = out);
        NEXT_FAST();
      }
      L_IVAR_SET: {
        uint32_t name_id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        // Leave value on stack — assignment expressions evaluate to the
        // assigned value. tos already holds it (write-through invariant).
        TcValue value = tos;
        int self_slot = find_self_slot(chunk);
        if (self_slot < 0 || tc_kind(vm.locals[self_slot]) != TC_VAL_OBJECT || !tc_as_object(vm.locals[self_slot])) {
          tc_error_set(err, "ivar set outside of an instance method (no self)");
          goto cleanup_fail;
        }
        TcRuntimeObject *self = tc_as_object(vm.locals[self_slot]);
        if (!self->fields) {
          self->fields = runtime_hash_new(0, err);
          if (!self->fields) goto cleanup_fail;
        }
        if (!hash_set_value(self->fields, chunk->consts[name_id], value, err)) goto cleanup_fail;
        NEXT_FAST();
      }
      L_CVAR_GET: {
        uint32_t name_id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        TcValue out = cvar_table ? hash_get_value(cvar_table, chunk->consts[name_id]) : tc_box_nil();
        vm.stack[vm.sp++] = (tos = out);
        NEXT_FAST();
      }
      L_CVAR_SET: {
        uint32_t name_id = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        TcValue value = tos;
        if (!cvar_table) {
          cvar_table = runtime_hash_new(0, err);
          if (!cvar_table) goto cleanup_fail;
        }
        if (!hash_set_value(cvar_table, chunk->consts[name_id], value, err)) goto cleanup_fail;
        NEXT_FAST();
      }
      // Sym-only case dispatch. Pops the scrutinee; if it's a sym,
      // linear-scans the off-band table by interned-bytes pointer
      // (1-cycle compare per entry). On match, jumps directly to the
      // arm body's start; otherwise (or when scrutinee isn't a sym)
      // jumps to default_target. Replaces an N-arm chain of
      // LOAD_LOCAL + EQ_CONST_BR + JUMP — three dispatches per arm
      // collapse to one. The dominant case-dispatch shape in
      // compiler/lib/lowering.w (`case t when :var ...`) post-EQ_CONST_BR
      // fusion was 12.7% of bootstrap dispatches; this folds the body
      // of that slice down to ~1/N of its prior dispatch count.
      L_CASE_SYM_LINEAR: {
        uint32_t tid = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 4;
        const TcCaseTable *table = &chunk->case_tables[tid];
        TcValue subject = tos;
        vm.sp--;
        uint32_t target = table->default_target;
        if (tc_kind(subject) == TC_VAL_SYMBOL) {
          const char *bytes = tc_str_bytes_only(subject);
          if (table->hash_keys) {
            uint32_t slot = (uint32_t)(((uintptr_t)bytes >> 3) * 2654435761u) & table->hash_mask;
            while (table->hash_keys[slot]) {
              if (table->hash_keys[slot] == bytes) {
                target = table->hash_targets[slot];
                break;
              }
              slot = (slot + 1u) & table->hash_mask;
            }
          } else {
            for (uint32_t i = 0; i < table->count; i++) {
              if (table->keys[i] == bytes) {
                target = table->targets[i];
                break;
              }
            }
          }
        }
        vm.ip = target;
        NEXT();  // pop-only — refresh tos
      }
      // Specialised `receiver[arg]` dispatch. Pops arg + receiver,
      // pushes receiver[arg]. Replaces a CALL "[]" argc=1 has_recv=1
      // (which, post-emit_call_op + matcher reorder, was already 1 op
      // + 12 operand bytes + arg-buffer setup + name-ptr compare +
      // pop receiver/args). On the BRACKETS hot path (~33M dispatches/run)
      // this collapses ~50-100 cycles per call to a single direct
      // kind-switch.
      L_INDEX: {
        TcValue arg = tos;
        TcValue receiver = vm.stack[vm.sp - 2];
        vm.sp -= 2;
        TcValue out;
        switch (tc_kind(receiver)) {
          case TC_VAL_WVALUE:
            if (w_is_wire_sequence(receiver) && value_is_int(arg)) {
              out = w_wire_sequence_get(receiver, value_as_int(arg));
            } else if (w_is_wire(receiver)) {
              out = w_wire_field_load(receiver, arg);
              if (out == W_UNDEF) out = tc_box_nil();
            } else if (w_is_node(receiver)) {
              out = tc_packed_node_get(receiver, arg);
            } else {
              out = tc_box_nil();
            }
            break;
          case TC_VAL_AST: {
            if (tc_as_ast_ptr(&receiver)->kind == TC_AST_HASH) {
              if (!ast_hash_lookup(*tc_as_ast_ptr(&receiver), arg, &out, err)) goto cleanup_fail;
            } else if (tc_as_ast_ptr(&receiver)->kind == TC_AST_ARRAY && tc_as_ast_ptr(&receiver)->as.array && value_is_int(arg)) {
              int64_t idx = value_as_int(arg);
              if (idx >= 0 && (size_t)idx < tc_as_ast_ptr(&receiver)->as.array->count) {
                if (!ast_to_value(tc_as_ast_ptr(&receiver)->as.array->items[idx], &out, err)) goto cleanup_fail;
              } else {
                out = tc_box_nil();
              }
            } else {
              out = tc_box_nil();
            }
            break;
          }
          case TC_VAL_HASH:
            out = tc_as_hash(receiver) ? hash_get_value(tc_as_hash(receiver), arg) : tc_box_nil();
            break;
          case TC_VAL_ARRAY: {
            if (!tc_as_array(receiver)) {
              out = tc_box_nil();
            } else if (value_is_int(arg)) {
              int64_t idx = value_as_int(arg);
              size_t n = tc_as_array(receiver)->size;
              if (idx < 0) idx += (int64_t)n;
              out = (idx >= 0 && (size_t)idx < n)
                        ? tc_as_array(receiver)->slots[idx]
                        : tc_box_nil();
            } else if (tc_kind(arg) == TC_VAL_HASH && tc_as_hash(arg)) {
              // Range slice: ast_compile.c lowers `:range` to a tagged hash
              // {__range__: true, from:, to:, exclusive:}. Recognize the tag
              // and produce a sub-array. Negative indices end-relative.
              TcRuntimeHash *rh = tc_as_hash(arg);
              int is_range = 0;
              TcValue from_v = tc_box_nil();
              TcValue to_v = tc_box_nil();
              int excl = 0;
              for (uint32_t k = 0; k < rh->used; k++) {
                TcValue key = rh->keys[k];
                if (key == TC_HASH_TOMBSTONE) continue;
                if (tc_kind(key) != TC_VAL_SYMBOL) continue;
                const char *kb = tc_str_bytes_only(key);
                size_t kl = tc_str_len(key);
                if (kl == 9 && memcmp(kb, "__range__", 9) == 0) is_range = 1;
                else if (kl == 4 && memcmp(kb, "from", 4) == 0) from_v = rh->values[k];
                else if (kl == 2 && memcmp(kb, "to", 2) == 0) to_v = rh->values[k];
                else if (kl == 9 && memcmp(kb, "exclusive", 9) == 0) {
                  excl = (tc_kind(rh->values[k]) == TC_VAL_WVALUE && tc_as_wvalue(rh->values[k]) == W_TRUE);
                }
              }
              if (is_range && value_is_int(from_v) && (value_is_int(to_v) || tc_kind(to_v) == TC_VAL_NIL)) {
                size_t n = tc_as_array(receiver)->size;
                int64_t lo = value_as_int(from_v);
                int64_t hi = (tc_kind(to_v) == TC_VAL_NIL) ? (int64_t)n - 1 : value_as_int(to_v);
                if (lo < 0) lo += (int64_t)n;
                if (hi < 0) hi += (int64_t)n;
                if (excl) hi -= 1;
                if (lo < 0) lo = 0;
                if (hi >= (int64_t)n) hi = (int64_t)n - 1;
                size_t result_n = (lo > hi) ? 0 : (size_t)(hi - lo + 1);
                TcRuntimeArray *sub = runtime_array_new(result_n, err);
                if (!sub) goto cleanup_fail;
                for (size_t k = 0; k < result_n; k++) {
                  sub->slots[k] = tc_as_array(receiver)->slots[lo + k];
                }
                out = tc_box_array(sub);
              } else {
                out = tc_box_nil();
              }
            } else {
              out = tc_box_nil();
            }
            break;
          }
          case TC_VAL_STRING: {
            out = tc_box_nil();
            if (value_is_int(arg)) {
              int64_t idx = value_as_int(arg);
              if (idx >= 0 && (size_t)idx < tc_str_len(receiver) &&
                  !make_string_value(tc_str_bytes_only(receiver) + idx, 1, &out, err)) {
                goto cleanup_fail;
              }
            }
            break;
          }
          default:
            out = tc_box_nil();
            break;
        }
        vm.stack[vm.sp++] = (tos = out);
        NEXT_FAST();
      }
      // Specialised `receiver.size` dispatch. Promoted from
      // CALL "size" argc=0 (~8M dispatches/run, 14% of CALL).
      L_SIZE_OF: {
        // Pop receiver, push size. Net sp unchanged — tos stays a valid
        // top after we update vm.stack[sp-1] in place.
        TcValue receiver = tos;
        int64_t size = 0;
        switch (tc_kind(receiver)) {
          case TC_VAL_WVALUE:
            if (w_is_wire_sequence(receiver)) {
              size = w_wire_sequence_size(receiver);
              break;
            }
            if (w_is_node(receiver)) {
              vm.stack[vm.sp - 1] = (tos = tc_size_of_packed_node(receiver));
              NEXT_FAST();
            }
            break;
          case TC_VAL_STRING: size = (int64_t)tc_str_len(receiver); break;
          case TC_VAL_ARRAY:  size = tc_as_array(receiver) ? (int64_t)tc_as_array(receiver)->size : 0; break;
          case TC_VAL_HASH:   size = tc_as_hash(receiver) ? (int64_t)tc_as_hash(receiver)->count : 0; break;
          case TC_VAL_AST:
            if (tc_as_ast_ptr(&receiver)->kind == TC_AST_ARRAY && tc_as_ast_ptr(&receiver)->as.array) size = (int64_t)tc_as_ast_ptr(&receiver)->as.array->count;
            else if (tc_as_ast_ptr(&receiver)->kind == TC_AST_HASH && tc_as_ast_ptr(&receiver)->as.hash) size = (int64_t)tc_as_ast_ptr(&receiver)->as.hash->count;
            break;
          case TC_VAL_OBJECT:
            /* StringBuffer: buffer_len is the current byte length. The
             * previous default:0 here answered 0 for every object —
             * StringBuffer#size returning 0 emptied every %w[...] literal
             * the self-hosted lexer scanned under stage 0 (word-flush is
             * gated on `word.size() > 0`). */
            if (tc_as_object(receiver) &&
                object_is_class(tc_as_object(receiver), "StringBuffer", 12)) {
              size = (int64_t)tc_as_object(receiver)->buffer_len;
            }
            break;
          default: break;
        }
        vm.stack[vm.sp - 1] = (tos = int_value(size));
        NEXT_FAST();
      }
      // INDEX_LL <recv_slot> <idx_slot>: peephole fusion of
      // LOAD_LOCAL recv ; LOAD_LOCAL idx ; INDEX. Skips two pushes
      // and one pop on the stack — both operands come straight from
      // the locals slot file.
      // Operand layout: [u32 recv_slot][u32 idx_slot][NOP][NOP].
      // The two trailing NOPs are padding so chunk byte offsets stay
      // stable for absolute jump targets.
      L_INDEX_LL: {
        uint32_t recv_slot = read_u32_at(&chunk->code[vm.ip]);
        uint32_t idx_slot = read_u32_at(&chunk->code[vm.ip + 4]);
        vm.ip += 10;  // skip operands + 2 NOP padding bytes
        TcValue receiver = vm.locals[recv_slot];
        TcValue arg = vm.locals[idx_slot];
        TcValue out;
        switch (tc_kind(receiver)) {
          case TC_VAL_WVALUE:
            if (w_is_wire_sequence(receiver) && value_is_int(arg)) {
              out = w_wire_sequence_get(receiver, value_as_int(arg));
            } else if (w_is_wire(receiver)) {
              out = w_wire_field_load(receiver, arg);
              if (out == W_UNDEF) out = tc_box_nil();
            } else if (w_is_node(receiver)) {
              out = tc_packed_node_get(receiver, arg);
            } else {
              out = tc_box_nil();
            }
            break;
          case TC_VAL_AST: {
            if (tc_as_ast_ptr(&receiver)->kind == TC_AST_HASH) {
              if (!ast_hash_lookup(*tc_as_ast_ptr(&receiver), arg, &out, err)) goto cleanup_fail;
            } else if (tc_as_ast_ptr(&receiver)->kind == TC_AST_ARRAY && tc_as_ast_ptr(&receiver)->as.array && value_is_int(arg)) {
              int64_t idx = value_as_int(arg);
              if (idx >= 0 && (size_t)idx < tc_as_ast_ptr(&receiver)->as.array->count) {
                if (!ast_to_value(tc_as_ast_ptr(&receiver)->as.array->items[idx], &out, err)) goto cleanup_fail;
              } else {
                out = tc_box_nil();
              }
            } else {
              out = tc_box_nil();
            }
            break;
          }
          case TC_VAL_HASH:
            out = tc_as_hash(receiver) ? hash_get_value(tc_as_hash(receiver), arg) : tc_box_nil();
            break;
          case TC_VAL_ARRAY: {
            if (!tc_as_array(receiver)) {
              out = tc_box_nil();
            } else if (value_is_int(arg)) {
              int64_t idx = value_as_int(arg);
              size_t n = tc_as_array(receiver)->size;
              if (idx < 0) idx += (int64_t)n;
              out = (idx >= 0 && (size_t)idx < n)
                        ? tc_as_array(receiver)->slots[idx]
                        : tc_box_nil();
            } else if (tc_kind(arg) == TC_VAL_HASH && tc_as_hash(arg)) {
              // Range slice: ast_compile.c lowers `:range` to a tagged hash
              // {__range__: true, from:, to:, exclusive:}. Recognize the tag
              // and produce a sub-array. Negative indices end-relative.
              TcRuntimeHash *rh = tc_as_hash(arg);
              int is_range = 0;
              TcValue from_v = tc_box_nil();
              TcValue to_v = tc_box_nil();
              int excl = 0;
              for (uint32_t k = 0; k < rh->used; k++) {
                TcValue key = rh->keys[k];
                if (key == TC_HASH_TOMBSTONE) continue;
                if (tc_kind(key) != TC_VAL_SYMBOL) continue;
                const char *kb = tc_str_bytes_only(key);
                size_t kl = tc_str_len(key);
                if (kl == 9 && memcmp(kb, "__range__", 9) == 0) is_range = 1;
                else if (kl == 4 && memcmp(kb, "from", 4) == 0) from_v = rh->values[k];
                else if (kl == 2 && memcmp(kb, "to", 2) == 0) to_v = rh->values[k];
                else if (kl == 9 && memcmp(kb, "exclusive", 9) == 0) {
                  excl = (tc_kind(rh->values[k]) == TC_VAL_WVALUE && tc_as_wvalue(rh->values[k]) == W_TRUE);
                }
              }
              if (is_range && value_is_int(from_v) && (value_is_int(to_v) || tc_kind(to_v) == TC_VAL_NIL)) {
                size_t n = tc_as_array(receiver)->size;
                int64_t lo = value_as_int(from_v);
                int64_t hi = (tc_kind(to_v) == TC_VAL_NIL) ? (int64_t)n - 1 : value_as_int(to_v);
                if (lo < 0) lo += (int64_t)n;
                if (hi < 0) hi += (int64_t)n;
                if (excl) hi -= 1;
                if (lo < 0) lo = 0;
                if (hi >= (int64_t)n) hi = (int64_t)n - 1;
                size_t result_n = (lo > hi) ? 0 : (size_t)(hi - lo + 1);
                TcRuntimeArray *sub = runtime_array_new(result_n, err);
                if (!sub) goto cleanup_fail;
                for (size_t k = 0; k < result_n; k++) {
                  sub->slots[k] = tc_as_array(receiver)->slots[lo + k];
                }
                out = tc_box_array(sub);
              } else {
                out = tc_box_nil();
              }
            } else {
              out = tc_box_nil();
            }
            break;
          }
          case TC_VAL_STRING: {
            out = tc_box_nil();
            if (value_is_int(arg)) {
              int64_t idx = value_as_int(arg);
              if (idx >= 0 && (size_t)idx < tc_str_len(receiver) &&
                  !make_string_value(tc_str_bytes_only(receiver) + idx, 1, &out, err)) {
                goto cleanup_fail;
              }
            }
            break;
          }
          default:
            out = tc_box_nil();
            break;
        }
        vm.stack[vm.sp++] = (tos = out);
        NEXT_FAST();
      }
      // SIZE_OF_LOCAL <slot>: peephole fusion of LOAD_LOCAL + SIZE_OF.
      // Operand layout: [u32 slot][NOP].
      L_SIZE_OF_LOCAL: {
        uint32_t slot = read_u32_at(&chunk->code[vm.ip]);
        vm.ip += 5;  // 4 operand bytes + 1 NOP padding
        TcValue receiver = vm.locals[slot];
        int64_t size = 0;
        switch (tc_kind(receiver)) {
          case TC_VAL_WVALUE:
            if (w_is_wire_sequence(receiver)) {
              size = w_wire_sequence_size(receiver);
              break;
            }
            if (w_is_node(receiver)) {
              vm.stack[vm.sp++] = (tos = tc_size_of_packed_node(receiver));
              NEXT_FAST();
            }
            break;
          case TC_VAL_STRING: size = (int64_t)tc_str_len(receiver); break;
          case TC_VAL_ARRAY:  size = tc_as_array(receiver) ? (int64_t)tc_as_array(receiver)->size : 0; break;
          case TC_VAL_HASH:   size = tc_as_hash(receiver) ? (int64_t)tc_as_hash(receiver)->count : 0; break;
          case TC_VAL_AST:
            if (tc_as_ast_ptr(&receiver)->kind == TC_AST_ARRAY && tc_as_ast_ptr(&receiver)->as.array) size = (int64_t)tc_as_ast_ptr(&receiver)->as.array->count;
            else if (tc_as_ast_ptr(&receiver)->kind == TC_AST_HASH && tc_as_ast_ptr(&receiver)->as.hash) size = (int64_t)tc_as_ast_ptr(&receiver)->as.hash->count;
            break;
          case TC_VAL_OBJECT:
            /* StringBuffer: buffer_len is the current byte length. The
             * previous default:0 here answered 0 for every object —
             * StringBuffer#size returning 0 emptied every %w[...] literal
             * the self-hosted lexer scanned under stage 0 (word-flush is
             * gated on `word.size() > 0`). */
            if (tc_as_object(receiver) &&
                object_is_class(tc_as_object(receiver), "StringBuffer", 12)) {
              size = (int64_t)tc_as_object(receiver)->buffer_len;
            }
            break;
          default: break;
        }
        vm.stack[vm.sp++] = (tos = int_value(size));
        NEXT_FAST();
      }
      // LOAD_EQ_CONST_BR <slot> <const_id> <target>: peephole fusion
      // of LOAD_LOCAL + EQ_CONST_BR. Operand layout:
      // [u32 slot][u32 const_id][u32 target][NOP][NOP][NOP].
      // The 3 trailing NOPs come from the original 14-byte sequence
      // (5-byte LOAD_LOCAL + 9-byte EQ_CONST_BR + 2-byte EQ_CONST_BR
      // padding); the 13-byte fused op leaves 3 bytes of padding.
      L_LOAD_EQ_CONST_BR: {
        uint32_t slot = read_u32_at(&chunk->code[vm.ip]);
        uint32_t cid = read_u32_at(&chunk->code[vm.ip + 4]);
        uint32_t target = read_u32_at(&chunk->code[vm.ip + 8]);
        vm.ip += 15;  // 12 operand bytes + 3 NOP padding bytes
        TcValue a = vm.locals[slot];
        TcValue b = chunk->consts[cid];
        int eq;
        if (tc_kind(a) == TC_VAL_INT && tc_kind(b) == TC_VAL_INT) eq = (tc_as_int(a) == tc_as_int(b));
        else if (tc_kind(a) == TC_VAL_SYMBOL && tc_kind(b) == TC_VAL_SYMBOL) eq = (tc_str_bytes_only(a) == tc_str_bytes_only(b));
        else eq = value_equal(a, b);
        if (!eq) vm.ip = target;
        NEXT_FAST();  // no stack mutation
      }
      L_ARITH: {
        // Inline int+int fast path for the most common arithmetic shapes
        // (ADD/SUB/MUL/LT/LTE/GT/GTE/BIT_*/MOD/DIV/SHL/SHR). Skips the
        // value_equal/string-concat/StringBuffer guards in int_binary
        // and the function call boundary itself. Falls through to
        // int_binary for non-int operands and POW.
        TcValue b = vm.stack[vm.sp - 1];
        TcValue a = vm.stack[vm.sp - 2];
        if (w_is_int(a) && w_is_int(b)) {
          int64_t av = w_as_int(a);
          int64_t bv = w_as_int(b);
          int64_t r = 0;
          int is_bool = 0;
          int handled = 1;
          switch (op) {
            case TC_OP_ADD: r = wrap_add(av, bv); break;
            case TC_OP_SUB: r = wrap_sub(av, bv); break;
            case TC_OP_MUL: r = wrap_mul(av, bv); break;
            case TC_OP_LT:  r = (av <  bv); is_bool = 1; break;
            case TC_OP_LTE: r = (av <= bv); is_bool = 1; break;
            case TC_OP_GT:  r = (av >  bv); is_bool = 1; break;
            case TC_OP_GTE: r = (av >= bv); is_bool = 1; break;
            case TC_OP_BIT_AND: r = av & bv; break;
            case TC_OP_BIT_OR:  r = av | bv; break;
            case TC_OP_BIT_XOR: r = av ^ bv; break;
            case TC_OP_SHL: r = wrap_shl(av, bv); break;
            case TC_OP_SHR: r = av >> bv; break;
            case TC_OP_MOD: if (bv == 0) { handled = 0; break; } r = av % bv; break;
            case TC_OP_DIV: if (bv == 0) { handled = 0; break; } r = av / bv; break;
            default: handled = 0; break;  // POW
          }
          if (handled) {
            vm.sp--;
            TcValue result = is_bool
              ? tc_box_wvalue(r ? W_TRUE : W_FALSE)
              : (r >= W_INT48_MIN && r <= W_INT48_MAX ? w_box_int(r) : tc_box_int(r));
            vm.stack[vm.sp - 1] = (tos = result);
            NEXT_FAST();
          }
        }
        if (!int_binary(&vm, op, err)) {
          goto cleanup_fail;
        }
        NEXT();
      }
      L_PRINT: {
        TcValue value = pop(&vm);
        tc_value_print(value, stdout);
        fputc('\n', stdout);
        if (!push(&vm, tc_box_nil(), err)) {
          goto cleanup_fail;
        }
        NEXT();
      }
      L_POP:
        --vm.sp;
        NEXT();
      L_JUMP: {
        uint32_t target = read_u32_at(&chunk->code[vm.ip]);
        vm.ip = target;
        NEXT_FAST();  // no stack mutation
      }
      L_JUMP_IF_FALSE: {
        uint32_t target = read_u32_at(&chunk->code[vm.ip]);
        TcValue value = vm.stack[--vm.sp];
        vm.ip = falsey(value) ? target : vm.ip + 4;
        NEXT();
      }
      L_AND_JUMP: {
        if (falsey(vm.stack[vm.sp - 1])) {
          vm.ip = read_u32_at(&chunk->code[vm.ip]);
        } else {
          vm.sp--;
          vm.ip += 4;
        }
        NEXT();
      }
      L_OR_JUMP: {
        if (falsey(vm.stack[vm.sp - 1])) {
          vm.sp--;
          vm.ip += 4;
        } else {
          vm.ip = read_u32_at(&chunk->code[vm.ip]);
        }
        NEXT();
      }
      // L_CALL and L_CALL_DISCARD share their implementation via
      // vm_call_body.inc, but the dispatch table points each opcode at
      // its own label so the indirect-branch predictor sees two distinct
      // targets. CNEXT is the one variant point: CALL pushes a return
      // value onto the stack, CALL_DISCARD's caller doesn't want it, so
      // the discard variant pops it (or — for the user-fn dispatch path
      // — sets discard_return[depth] so L_RETURN drops the result after
      // the called frame returns). The compiler inlines two specialised
      // copies of the ~900-line body, with the unused branch dead-code
      // eliminated in each.
      L_CALL: {
        vm.frames[vm.call_depth].discard_return = 0;
#define CNEXT() NEXT()
#define DISCARD_NOP_BYTES 0
#include "vm_call_body.inc"
#undef DISCARD_NOP_BYTES
#undef CNEXT
      }
      L_CALL_DISCARD: {
        vm.frames[vm.call_depth].discard_return = 1;
#define CNEXT() do { vm.sp--; NEXT(); } while (0)
#define DISCARD_NOP_BYTES 1
#include "vm_call_body.inc"
#undef DISCARD_NOP_BYTES
#undef CNEXT
      }
      L_DESTRUCTURE: {
        uint32_t a = read_u32(&vm);
        uint32_t b = read_u32(&vm);
        TcValue src = pop(&vm);
        uint32_t mode = b >> 28;
        int64_t after = (int64_t)(b & 0x0FFFFFFFu);
        int64_t size = destructure_size(src);
        TcValue out = tc_box_nil();
        if (mode == 1) {
          int64_t start = (int64_t)a;
          int64_t stop = size - after < start ? start : size - after;
          TcRuntimeArray *rest = runtime_array_new((size_t)(stop - start), err);
          if (!rest) goto cleanup_fail;
          for (int64_t i = start; i < stop; i++) {
            if (!destructure_elem(src, i, &rest->slots[i - start], err)) {
              runtime_array_free(rest);
              goto cleanup_fail;
            }
          }
          out = tc_box_array(rest);
        } else {
          int64_t idx = (int64_t)a;
          if (mode == 2) {
            int64_t start = (int64_t)(a & 0xFFFFu);
            idx = (size - after < start ? start : size - after) + (int64_t)(a >> 16);
          }
          if (!destructure_elem(src, idx, &out, err)) goto cleanup_fail;
        }
        if (!push(&vm, out, err)) goto cleanup_fail;
        NEXT();
      }
      L_ARRAY: {
        uint32_t count = read_u32(&vm);
        TcRuntimeArray *array = runtime_array_new(count, err);
        if (!array) {
          goto cleanup_fail;
        }
        for (uint32_t i = count; i > 0; i--) array->slots[i - 1] = pop(&vm);
        if (!push(&vm, tc_box_array(array), err)) {
          runtime_array_free(array);
          goto cleanup_fail;
        }
        NEXT();
      }
      L_TYPED_ARRAY: {
        TcValue size_v = pop(&vm);
        if (!value_is_int(size_v)) {
          tc_error_set(err, "typed array size must be integer");
          goto cleanup_fail;
        }
        int64_t n = value_as_int(size_v);
        if (n < 0) n = 0;
        TcRuntimeArray *array = runtime_array_new((size_t)n, err);
        if (!array) {
          goto cleanup_fail;
        }
        TcValue zero = w_box_int(0);
        for (size_t i = 0; i < (size_t)n; i++) array->slots[i] = zero;
        if (!push(&vm, tc_box_array(array), err)) {
          runtime_array_free(array);
          goto cleanup_fail;
        }
        NEXT();
      }
      L_CASE_MATCH: {
        // case `subject` when `pattern`: ranges check cover, others fall
        // back to value_equal. Pattern arrives on TOS, subject below it.
        TcValue pattern = pop(&vm);
        TcValue subject = pop(&vm);
        int matched = 0;
        if (tc_kind(pattern) == TC_VAL_HASH && tc_as_hash(pattern)) {
          // Tagged-range hash from ast_compile.c's :range lowering.
          TcRuntimeHash *rh = tc_as_hash(pattern);
          int is_range = 0;
          TcValue from_v = tc_box_nil();
          TcValue to_v = tc_box_nil();
          int excl = 0;
          for (uint32_t k = 0; k < rh->used; k++) {
            TcValue key = rh->keys[k];
            if (key == TC_HASH_TOMBSTONE) continue;
            if (tc_kind(key) != TC_VAL_SYMBOL) continue;
            const char *kb = tc_str_bytes_only(key);
            size_t kl = tc_str_len(key);
            if (kl == 9 && memcmp(kb, "__range__", 9) == 0) is_range = 1;
            else if (kl == 4 && memcmp(kb, "from", 4) == 0) from_v = rh->values[k];
            else if (kl == 2 && memcmp(kb, "to", 2) == 0) to_v = rh->values[k];
            else if (kl == 9 && memcmp(kb, "exclusive", 9) == 0) {
              excl = (tc_kind(rh->values[k]) == TC_VAL_WVALUE && tc_as_wvalue(rh->values[k]) == W_TRUE);
            }
          }
          if (is_range && value_is_int(subject) && value_is_int(from_v) &&
              (value_is_int(to_v) || tc_kind(to_v) == TC_VAL_NIL)) {
            int64_t s = value_as_int(subject);
            int64_t lo = value_as_int(from_v);
            int64_t hi = (tc_kind(to_v) == TC_VAL_NIL) ? INT64_MAX : value_as_int(to_v);
            if (excl) hi -= 1;
            matched = (s >= lo && s <= hi);
          } else {
            matched = value_equal(subject, pattern);
          }
        } else {
          matched = value_equal(subject, pattern);
        }
        if (!push(&vm, tc_box_wvalue(matched ? W_TRUE : W_FALSE), err)) goto cleanup_fail;
        NEXT();
      }
      L_HASH: {
        uint32_t count = read_u32(&vm);
        TcRuntimeHash *hash = runtime_hash_new(count, err);
        if (!hash) {
          goto cleanup_fail;
        }
        /* Pairs sit on the stack in source order (k0 v0 k1 v1 ...); read
         * them in place so the literal's insertion order is source order,
         * then drop the whole group. Popping pairwise would reverse it. */
        size_t need = (size_t)count * 2;
        if (vm.sp < need) {
          tc_error_set(err, "hash literal stack underflow");
          goto cleanup_fail;
        }
        size_t base = vm.sp - need;
        for (uint32_t i = 0; i < count; i++) {
          if (!hash_set_value(hash, vm.stack[base + i * 2],
                              vm.stack[base + i * 2 + 1], err)) {
            goto cleanup_fail;
          }
        }
        vm.sp = base;
        if (!push(&vm, tc_box_hash(hash), err)) {
          goto cleanup_fail;
        }
        NEXT();
      }
      L_RETURN:
        if (vm.call_depth > 0) {
          TcValue returned = pop(&vm);
          size_t depth = --vm.call_depth;
          TcValue value = vm.frames[depth].has_return_override ? vm.frames[depth].return_override : returned;
          vm.ip = vm.frames[depth].return_ip;
          if (vm.frames[depth].saved_locals_active) {
            const TcFunction *returning = vm.frames[depth].function;
            if (returning && returning->touched_slots_analyzed) {
              const TcValue *slot_base = vm.saved_locals_pool + depth * vm.saved_locals_stride;
              for (uint32_t i = 0; i < returning->touched_slot_count; i++) {
                vm.locals[returning->touched_slots[i]] = slot_base[i];
              }
            } else {
              memcpy(vm.locals, vm.saved_locals_pool + depth * vm.saved_locals_stride,
                     vm.chunk->local_count * sizeof(TcValue));
            }
            vm.frames[depth].saved_locals_active = 0;
          }
          if (!push(&vm, value, err)) {
            goto cleanup_fail;
          }
          // CALL_DISCARD: the caller did not want this return value.
          // The flag was stashed at the caller's depth (== `depth`
          // here, after the post-decrement). Clear it so a later
          // non-discard call doesn't reuse the slot.
          if (vm.frames[depth].discard_return) {
            vm.sp--;
            vm.frames[depth].discard_return = 0;
          }
          NEXT();
        }
        *result = pop(&vm);
        goto cleanup_ok;
  }
#undef NEXT
cleanup_ok:
  if (process_status) *process_status = vm.process_status;
  runtime_array_free(vm.argv);
  free(vm.saved_locals_pool);
  free(vm.locals);
  return 1;
cleanup_fail:
  runtime_array_free(vm.argv);
  free(vm.saved_locals_pool);
  free(vm.locals);
  return 0;
}

int tc_vm_run_args(const TcChunk *chunk, int argc, char **argv, TcValue *result, TcError *err) {
  return tc_vm_run_args_status(chunk, argc, argv, result, NULL, err);
}

int tc_vm_run(const TcChunk *chunk, TcValue *result, TcError *err) {
  return tc_vm_run_args(chunk, 0, NULL, result, err);
}
