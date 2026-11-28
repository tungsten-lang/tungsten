/*
 * test_node_arena.c — smoke test for the slab-AST node arenas.
 *
 * Verifies:
 *   1. w_node_arena_init() preserves lazy allocation.
 *   2. w_node_alloc(kind, sc) returns exact-width word offsets.
 *   3. The returned W_PACKED_NODE WValue round-trips: w_is_node /
 *      w_node_kind / w_node_size_class / w_node_offset extract the
 *      same values that were boxed in.
 *   4. realloc-doubling fires when cursor reaches cap, and post-realloc
 *      allocations continue from the correct offset.
 *   5. w_node_arena_reset() invalidates the generation, rewinds the cursor,
 *      and retains the high-water allocation for reuse.
 *   6. Packed WIRE handles use their reserved compact-tier marker, preserve
 *      symbol/value fields, clone independently, and reuse arena capacity.
 */

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <assert.h>
#include <string.h>
#include <unistd.h>
#include "../runtime.h"  /* pulls in wvalue.h transitively */
#include "../ast_schema_generated.h"

static int failures = 0;
#define CHECK(cond, msg) do { \
    if (!(cond)) { fprintf(stderr, "FAIL: %s (line %d)\n", msg, __LINE__); failures++; } \
} while (0)

static void test_init_state(void) {
    w_node_arena_init();
    CHECK(g_node_arena.base == NULL, "word arena stays lazy");
    CHECK(g_node_arena.cap == 0, "word arena has no eager capacity");
    CHECK(g_node_arena.cursor == 0, "cursor starts at zero before first touch");
}

static void test_alloc_roundtrip(void) {
    /* Program has one field word. */
    WValue n = w_node_alloc(/*KIND_PROGRAM=*/92, /*layout class=*/0);
    CHECK(w_is_node(n),                "result is W_PACKED_NODE");
    CHECK(w_node_kind(n) == 92,        "kind round-trips");
    CHECK(w_node_size_class(n) == 0,   "size_class round-trips");
    CHECK(w_node_offset(n) == 1,       "first alloc follows reserved offset 0");

    /* Exact widths: And=2, Assign=3, Program=1. */
    WValue a = w_node_alloc(33, 0);
    WValue b = w_node_alloc(35, 1);
    WValue c = w_node_alloc(92, 0);
    CHECK(w_node_offset(a) == 2, "SC_0 second offset is 2");
    CHECK(w_node_offset(b) == 4, "three-word node follows two-word node");
    CHECK(w_node_offset(c) == 7, "one-word node follows exact three words");
    CHECK(w_node_kind(a) == 33,  "second kind ok");
    CHECK(w_node_kind(b) == 35,  "third kind ok");
    CHECK(w_node_kind(c) == 92,  "fourth kind ok");
}

static void test_kind_bits_max(void) {
    /* Confirm the generated schema boundary round-trips. Derive its layout
     * class from the generated width so this test follows future additions. */
    uint32_t width = W_AST_KIND_WIDTH[W_AST_KIND_MAX];
    int sc = width <= 2 ? 0 : (width == 3 ? 1 : 2);
    WValue n = w_node_alloc(W_AST_KIND_MAX, sc);
    CHECK(w_node_kind(n) == W_AST_KIND_MAX, "current maximum kind round-trips");
}

static void test_realloc_doubling(void) {
    /* Fill the exact-width arena with one-word Program nodes. */
    WValue first = w_node_alloc(92, 0);
    (void)first;
    uint32_t initial_cap = g_node_arena.cap;
    CHECK(initial_cap > 0, "initial word capacity is positive");

    /* Fill through the final available offset. */
    while (g_node_arena.cursor < initial_cap) {
        WValue n = w_node_alloc(92, 0);
        (void)n;
    }
    CHECK(g_node_arena.cursor == initial_cap, "cursor at cap before realloc");
    CHECK(g_node_arena.cap == initial_cap, "cap unchanged before realloc");

    /* Next alloc triggers realloc-doubling. */
    WValue trigger = w_node_alloc(92, 0);
    CHECK(g_node_arena.cap == initial_cap * 2, "cap doubled on overflow");
    CHECK(w_node_offset(trigger) == initial_cap,  "offset continues past initial cap");
    /* Read back a slot from BEFORE the realloc to ensure data survived
     * the (potentially-moving) realloc. We didn't write any payload, so
     * just check the base is non-null and the offset is still in range. */
    CHECK(g_node_arena.base != NULL, "base still valid post-realloc");
}

static void test_reset(void) {
    WValue *retained_base = g_node_arena.base;
    uint32_t retained_cap = g_node_arena.cap;
    w_node_arena_reset();
    CHECK(g_node_arena.base == retained_base, "word arena base retained");
    CHECK(g_node_arena.cursor == 1, "cursor preserves offset zero");
    CHECK(g_node_arena.cap == retained_cap, "word arena capacity retained");
}

static void test_reuse_after_reset(void) {
    /* A fresh init+alloc after reset should work like the first time. */
    w_node_arena_init();
    WValue n = w_node_alloc(92, 0);
    CHECK(w_node_kind(n) == 92,        "kind ok after reset+reinit");
    CHECK(w_node_offset(n) == 1,       "offset resets to 1 on reinit");
    w_node_arena_reset();
}

static void test_wire_arena(void) {
    WValue key_op = w_box_int(11);
    WValue key_arg = w_box_int(12);
    WValue original = w_wire_alloc(/*stable opcode kind=*/37, 2);

    CHECK(w_is_wire(original), "WIRE allocation returns a packed WIRE handle");
    CHECK(!w_is_node(original), "WIRE handle is not classified as an AST node");
    CHECK(w_wire_kind(original) == 37, "WIRE opcode kind round-trips");
    CHECK(w_wire_offset(original) == 1, "first WIRE record starts after offset zero");

    w_wire_field_store_at(original, 0, key_op, w_box_int(37));
    w_wire_field_store_at(original, 1, key_arg, w_box_int(99));
    CHECK(w_wire_field_count(original) == 2,
          "WIRE canonical field count round-trips");
    CHECK(w_wire_field_symbol_at(original, 0) == key_op &&
          w_wire_field_symbol_at(original, 1) == key_arg,
          "WIRE canonical field symbols preserve schema order");
    CHECK(w_as_int(w_wire_field_value_at(original, 0)) == 37 &&
          w_as_int(w_wire_field_value_at(original, 1)) == 99,
          "WIRE canonical field values support ordinal walking");
    CHECK(w_as_int(w_wire_field_load(original, key_arg)) == 99,
          "WIRE field lookup round-trips");
    CHECK(w_wire_field_load(original, w_box_int(404)) == W_UNDEF,
          "missing WIRE field returns W_UNDEF");

    WValue clone = w_wire_clone(original);
    w_wire_field_store(clone, key_arg, w_box_int(100));
    CHECK(w_as_int(w_wire_field_load(original, key_arg)) == 99,
          "WIRE clone does not mutate original record");
    CHECK(w_as_int(w_wire_field_load(clone, key_arg)) == 100,
          "WIRE clone accepts in-place field rewrite");

    /* Compatibility records are allowed to use a noncanonical field order.
     * A kind-shaped cache must verify its remembered ordinal before using it. */
    WValue reordered = w_wire_alloc(/*same kind=*/37, 2);
    w_wire_field_store_at(reordered, 0, key_arg, w_box_int(201));
    w_wire_field_store_at(reordered, 1, key_op, w_box_int(202));
    CHECK(w_as_int(w_wire_field_load(original, key_arg)) == 99,
          "WIRE field lookup primes the canonical kind ordinal");
    CHECK(w_as_int(w_wire_field_load(reordered, key_arg)) == 201,
          "WIRE kind cache falls back for a reordered compatibility record");
    CHECK(w_as_int(w_wire_field_load(original, key_arg)) == 99,
          "WIRE field lookup reprimes the canonical kind ordinal");
    w_wire_field_store(reordered, key_arg, w_box_int(203));
    CHECK(w_as_int(w_wire_field_load(reordered, key_arg)) == 203,
          "WIRE kind cache stores through a reordered compatibility record");

    WValue *retained_base = g_wire_arena.base;
    uint32_t retained_cap = g_wire_arena.cap;
    int64_t retained_mark = w_wire_store_mark();
    WValue retained = original;
    w_wire_store_reset(retained_mark);
    CHECK(g_wire_arena.cursor == (uint32_t)retained_mark,
          "WIRE reset can preserve an immutable prefix");
    CHECK(w_as_int(w_wire_field_load(retained, key_arg)) == 99,
          "WIRE retained-prefix handles remain readable");
    WValue overlay = w_wire_alloc(38, 1);
    CHECK(w_wire_offset(overlay) == (uint32_t)retained_mark,
          "WIRE overlay begins at the retained watermark");
    w_wire_store_reset(0);
    CHECK(g_wire_arena.base == retained_base, "WIRE reset retains high-water buffer");
    CHECK(g_wire_arena.cursor == 1, "WIRE reset rewinds to first valid offset");
    CHECK(g_wire_arena.cap == retained_cap, "WIRE reset retains capacity");
}

static void test_wire_sequence(void) {
    WValue source = w_array_new_inline(65, 3);
    w_as_array(source)->slots[0] = w_box_int(11);
    w_as_array(source)->slots[1] = w_box_int(22);
    w_as_array(source)->slots[2] = w_box_int(33);
    WValue sequence = w_wire_sequence_from_array(source);

    CHECK(w_is_wire(sequence), "WIRE sequence is a packed WIRE handle");
    CHECK(w_is_wire_sequence(sequence), "WIRE sequence has its dedicated kind");
    CHECK(w_wire_kind(sequence) == W_WIRE_SEQUENCE_KIND,
          "WIRE sequence kind round-trips");
    CHECK(w_wire_sequence_size(sequence) == 3,
          "WIRE sequence size round-trips");
    CHECK(w_as_int(w_wire_sequence_get(sequence, 0)) == 11 &&
          w_as_int(w_wire_sequence_get(sequence, -1)) == 33,
          "WIRE sequence supports positive and negative indexing");
    CHECK(w_wire_sequence_get(sequence, 3) == W_NIL,
          "WIRE sequence out-of-bounds read returns nil");
    w_wire_sequence_set(sequence, 1, w_box_int(44));
    CHECK(w_as_int(w_wire_sequence_get(sequence, 1)) == 44,
          "WIRE sequence supports in-place updates");

    WValue clone = w_wire_clone(sequence);
    w_wire_sequence_set(clone, 1, w_box_int(55));
    CHECK(w_as_int(w_wire_sequence_get(sequence, 1)) == 44 &&
          w_as_int(w_wire_sequence_get(clone, 1)) == 55,
          "WIRE sequence clone has independent dense storage");

    WValue empty_source = w_array_new_inline(65, 0);
    WValue empty = w_wire_sequence_from_array(empty_source);
    CHECK(w_is_wire_sequence(empty) && w_wire_offset(empty) == 0,
          "empty WIRE sequence uses the offset-zero singleton");
    CHECK(w_wire_sequence_size(empty) == 0 &&
          w_wire_sequence_get(empty, 0) == W_NIL,
          "empty WIRE sequence is readable without arena allocation");
    w_wire_store_reset(0);
}

static void test_wire_builder_records(void) {
    static const char *function_names[25] = {
        "name", "original_name", "params", "extra_params", "return_type",
        "is_toplevel", "blocks", "var_slots", "var_slot_types", "next_temp",
        "next_label", "next_var", "next_scope", "loop_stack", "eh_depth",
        "ensure_stack", "case_stack", "scope_recycle_stack", "recycle_vars",
        "dynamic_method_calls", "dynamic_method_call_keys",
        "reflective_method_access", "is_memoized", "exit_label", "result_slot"
    };
    WValue fields = w_array_new_inline(65, 25);
    for (int i = 0; i < 25; i++)
        w_as_array(fields)->slots[i] = w_symbol(function_names[i]);
    WValue params = w_array_new_empty();
    WValue function = w_wire_function_record_new(
        fields, w_string("worker"), params, w_string("i64"), W_FALSE,
        w_array_new_empty());

    CHECK(w_wire_kind(function) == 265 && w_wire_field_count(function) == 25,
          "fixed function builder preserves canonical WIRE shape");
    CHECK(w_wire_field_load(function, w_symbol("next_temp")) == w_box_int(0),
          "fixed function builder boxes numeric counters");
    WValue scope = w_wire_field_load(function, w_symbol("scope_recycle_stack"));
    CHECK(w_is_array(scope) && w_as_array(scope)->size == 1 &&
          w_as_array(scope)->slots[0] == W_NIL,
          "fixed function builder initializes the function recycle scope");

    WValue block_fields = w_array_new_inline(65, 2);
    w_as_array(block_fields)->slots[0] = w_symbol("label");
    w_as_array(block_fields)->slots[1] = w_symbol("instructions");
    WValue block = w_wire_block_record_new(block_fields, w_string("entry"));
    CHECK(w_wire_kind(block) == 266 && w_wire_field_count(block) == 2 &&
          w_is_array(w_wire_field_load(block, w_symbol("instructions"))),
          "fixed block builder initializes its instruction Array");
    w_wire_store_reset(0);
}

static void test_content_temp_map(void) {
    WValue state = w_content_temp_map_new(w_box_int(4), w_box_int(2));
    w_content_temp_map_seed(state, w_string("%left"), w_box_int(0));
    w_content_temp_map_seed(state, w_string("%right"), w_box_int(1));

    CHECK(w_as_int(w_content_temp_norm(w_string("%left"), state)) == 0 &&
          w_as_int(w_content_temp_norm(w_string("%right"), state)) == 1,
          "content temp map preserves named parameter ordinals");
    CHECK(w_as_int(w_content_temp_norm(w_string("%t3"), state)) == 2 &&
          w_as_int(w_content_temp_norm(w_string("%t3"), state)) == 2,
          "content temp map memoizes dense WIRE temporaries by ordinal");
    CHECK(w_as_int(w_content_temp_norm(w_string("%t1"), state)) == 3,
          "content temp map assigns canonical order rather than raw ordinal");
    CHECK(w_as_int(w_content_temp_norm(w_string("%tmp"), state)) == 4 &&
          w_as_int(w_content_temp_norm(w_string("%tmp"), state)) == 4,
          "content temp map falls back for nonstandard names");

    WValue collision = w_content_temp_map_new(w_box_int(2), w_box_int(1));
    w_content_temp_map_seed(collision, w_string("%t0"), w_box_int(0));
    CHECK(w_as_int(w_content_temp_norm(w_string("%t0"), collision)) == 0,
          "content temp map preserves parameter/temp spelling collisions");
}

static WValue canonical_symbol(const char *name) {
    WValue symbol = w_symbol(name);
    if (w_is_slab_sym(symbol))
        symbol = w_box_slab_sym(w_as_slab_index(symbol));
    return symbol;
}

static void test_core_graph_snapshot(void) {
    char path[] = "/tmp/tungsten-core-graph.XXXXXX";
    int fd = mkstemp(path);
    CHECK(fd >= 0, "snapshot test creates a temporary path");
    if (fd < 0) return;
    close(fd);
    unlink(path);

    WValue field = canonical_symbol("original_name");
    WValue wire = w_wire_alloc_reserve(265, 2, 3);
    w_wire_field_store_at(wire, 0, canonical_symbol("name"), w_string("worker"));
    w_wire_field_store_at(wire, 1, field, w_string("original"));

    WValue sequence_source = w_array_new_inline(65, 2);
    w_as_array(sequence_source)->slots[0] = w_string("left");
    w_as_array(sequence_source)->slots[1] = w_string("right");
    WValue sequence = w_wire_sequence_from_array(sequence_source);
    w_wire_field_store(wire, canonical_symbol("args"), sequence);

    WValue shared = w_array_new_inline(65, 2);
    w_as_array(shared)->slots[0] = wire;
    w_as_array(shared)->slots[1] = wire;
    WValue root = w_hash_new();
    w_hash_set(root, canonical_symbol("items"), shared);
    w_hash_set(root, canonical_symbol("self"), root);

    WValue ast_name = w_ast_intern_node(/*KIND_VAR=*/22,
                                        w_string("cached_name"));
    WValue ast_char = w_box_node_compact(/*KIND_CHAR=*/1, (uint64_t)'Z');
    WValue ast_nil = w_box_node_compact(/*KIND_NIL_LIT=*/15, 0);
    WValue ast_children_source = w_array_new_inline(65, 3);
    w_as_array(ast_children_source)->slots[0] = ast_name;
    w_as_array(ast_children_source)->slots[1] = ast_char;
    w_as_array(ast_children_source)->slots[2] = ast_nil;
    WValue ast_children = w_ast_freeze_if_array(ast_children_source);
    WValue ast_program = w_node_alloc(/*KIND_PROGRAM=*/92, 0);
    w_node_field_store(ast_program, 0, ast_children);
    w_ast_sparse_set(ast_program, (int64_t)canonical_symbol("source_path"),
                     w_string("cached.w"));
    WValue location_path = w_string("cached-location.w");
    WValue location_source = w_string("a\xc3\xa9\nz");
    int64_t old_file_id = w_loc_register_source_text(location_path,
                                                      location_source);
    CHECK(old_file_id > 0, "source text registers a location table");
    WValue old_location = w_location_file_offset((int)old_file_id, 3);
    w_ast_sparse_set(ast_program, (int64_t)canonical_symbol("loc"),
                     old_location);
    WValue ast_shared = w_array_new_inline(65, 2);
    w_as_array(ast_shared)->slots[0] = ast_program;
    w_as_array(ast_shared)->slots[1] = ast_program;
    w_hash_set(root, canonical_symbol("ast"), ast_shared);
    WValue ast_bigint = w_bigint_from_dec_str(
        w_string("123456789012345678901234567890123456789"));
    w_hash_set(root, canonical_symbol("bigint"), ast_bigint);

    WValue path_value = w_string(path);
    CHECK(w_core_cache_write(path_value, root) == W_TRUE,
          "compiler graph snapshot writes atomically");
    w_wire_store_reset(0);
    w_node_arena_reset();
    WValue restored = w_core_cache_read(path_value);
    CHECK(w_is_hash(restored), "compiler graph snapshot restores the root Hash");
    CHECK(w_hash_get(restored, canonical_symbol("self")) == restored,
          "compiler graph snapshot preserves Hash cycles");
    WValue restored_items = w_hash_get(restored, canonical_symbol("items"));
    CHECK(w_is_array(restored_items) && w_as_array(restored_items)->size == 2,
          "compiler graph snapshot restores polymorphic Arrays");
    if (w_is_array(restored_items) && w_as_array(restored_items)->size == 2) {
        WValue first = w_as_array(restored_items)->slots[0];
        WValue second = w_as_array(restored_items)->slots[1];
        CHECK(first == second, "compiler graph snapshot preserves shared WIRE handles");
        CHECK(w_is_wire(first) && w_wire_kind(first) == 265,
              "compiler graph snapshot restores WIRE kind");
        CHECK(w_string_content_equal(w_wire_field_load(first, field),
                                     w_string("original")) == W_TRUE,
              "restored canonical slab symbol addresses its WIRE field");
        WValue restored_sequence = w_wire_field_load(first,
                                                      canonical_symbol("args"));
        CHECK(w_is_wire_sequence(restored_sequence) &&
              w_wire_sequence_size(restored_sequence) == 2,
              "compiler graph snapshot restores dense WIRE sequences");
        CHECK(w_string_content_equal(w_wire_sequence_get(restored_sequence, 0),
                                     w_string("left")) == W_TRUE &&
              w_string_content_equal(w_wire_sequence_get(restored_sequence, 1),
                                     w_string("right")) == W_TRUE,
              "restored WIRE sequence preserves canonical element order");
    }

    WValue restored_ast = w_hash_get(restored, canonical_symbol("ast"));
    CHECK(w_is_array(restored_ast) && w_as_array(restored_ast)->size == 2,
          "compiler graph snapshot restores AST roots");
    if (w_is_array(restored_ast) && w_as_array(restored_ast)->size == 2) {
        WValue first = w_as_array(restored_ast)->slots[0];
        WValue second = w_as_array(restored_ast)->slots[1];
        CHECK(first == second,
              "compiler graph snapshot preserves shared AST node handles");
        CHECK(w_is_node(first) && w_node_kind(first) == 92,
              "compiler graph snapshot restores AST node kind");
        CHECK(w_string_content_equal(
                  w_ast_sparse_get(first,
                      (int64_t)canonical_symbol("source_path")),
                  w_string("cached.w")) == W_TRUE,
              "compiler graph snapshot restores AST sparse metadata");
        WValue children = w_node_field_load(first, 0);
        CHECK(w_is_body(children) && w_unbox_body_length(children) == 3,
              "compiler graph snapshot restores packed AST bodies");
        if (w_is_body(children) && w_unbox_body_length(children) == 3) {
            WValue name = w_body_arena_get(w_unbox_body_offset(children), 0);
            WValue character = w_body_arena_get(w_unbox_body_offset(children), 1);
            WValue nil_node = w_body_arena_get(w_unbox_body_offset(children), 2);
            CHECK(w_is_node(name) && w_node_kind(name) == 22 &&
                  (name & W_NODE_PREFIX_MASK) != 0 &&
                  w_string_content_equal(w_ast_intern_str_of(name),
                                         w_string("cached_name")) == W_TRUE,
                  "compiler graph snapshot restores interned AST leaves by bytes");
            CHECK(w_is_node(character) && w_node_kind(character) == 1 &&
                  w_node_offset(character) == (uint64_t)'Z',
                  "compiler graph snapshot restores inline AST leaves");
            CHECK(w_is_node(nil_node) && w_node_kind(nil_node) == 15 &&
                  w_node_offset(nil_node) == 0,
                  "compiler graph snapshot restores singleton AST leaves");
        }
    }
    WValue restored_bigint = w_hash_get(restored, canonical_symbol("bigint"));
    CHECK(w_is_bigint(restored_bigint) &&
          w_string_content_equal(w_bigint_to_s(restored_bigint, w_int(10)),
                                 w_string("123456789012345678901234567890123456789")) == W_TRUE,
          "compiler graph snapshot restores BigInts canonically");

    WValue second_location_path = w_string("restored-location.w");
    int64_t new_file_id = w_loc_register_source_text(second_location_path,
                                                      location_source);
    CHECK(new_file_id > 0 && new_file_id != old_file_id,
          "a distinct source path receives a distinct location table");
    CHECK(w_loc_line_for_offset(new_file_id, 3) == 2 &&
          w_loc_col_for_offset(new_file_id, 3) == 1 &&
          w_loc_line_for_offset(new_file_id, 4) == 2 &&
          w_loc_col_for_offset(new_file_id, 4) == 2,
          "source text registration uses UTF-8 codepoint offsets");
    w_wire_store_reset(0);
    w_node_arena_reset();
    WValue rebased = w_core_cache_read_rebase_locations(
        path_value, w_int(old_file_id), w_int(new_file_id));
    WValue rebased_ast_array = w_hash_get(rebased, canonical_symbol("ast"));
    WValue rebased_program = w_is_array(rebased_ast_array)
        ? w_as_array(rebased_ast_array)->slots[0] : W_NIL;
    WValue rebased_location = w_is_node(rebased_program)
        ? w_ast_sparse_get(rebased_program,
                           (int64_t)canonical_symbol("loc")) : W_NIL;
    CHECK(w_is_location(rebased_location) &&
          w_location_mode(rebased_location) == 2 &&
          w_unbox_location_file_id(rebased_location) == new_file_id &&
          w_unbox_location_offset(rebased_location) == 3,
          "AST cache restore rebases matching FileOffset locations");

    FILE *corrupt = fopen(path, "wb");
    CHECK(corrupt != NULL, "snapshot corruption fixture opens");
    if (corrupt) {
        fwrite("bad", 1, 3, corrupt);
        fclose(corrupt);
    }
    CHECK(w_core_cache_read(path_value) == W_NIL,
          "truncated compiler graph snapshot fails closed");
    unlink(path);
}

static void test_wire_packed_and_overflow(void) {
    w_wire_store_reset(0);

    /* Kind 1 = add_i64: schema ["lhs", "rhs", "temp"], extra_cap = 0. */
    int64_t mark_before = w_wire_store_mark();
    WValue inst = w_wire_packed_3(1, w_string("%a"), w_string("%b"), w_string("%sum"));
    int64_t mark_after = w_wire_store_mark();
    CHECK(mark_after - mark_before == 4,
          "packed 3-field WIRE record occupies exactly 4 arena words (1 header + 3 values)");
    CHECK(w_wire_kind_extern(inst) == 1 && w_is_wire_extern(inst) == 1,
          "packed WIRE handle encodes kind and marker bits");
    CHECK(w_wire_field_count(inst) == 3, "packed record reports fixed field count");
    CHECK(w_string_content_equal(w_wire_slot_load(inst, 0), w_string("%a")) == W_TRUE &&
          w_string_content_equal(w_wire_slot_load(inst, 1), w_string("%b")) == W_TRUE &&
          w_string_content_equal(w_wire_slot_load(inst, 2), w_string("%sum")) == W_TRUE,
          "w_wire_slot_load reads packed fixed slots by index");
    CHECK(w_wire_field_symbol_at(inst, 0) == canonical_symbol("lhs") &&
          w_wire_field_symbol_at(inst, 1) == canonical_symbol("rhs") &&
          w_wire_field_symbol_at(inst, 2) == canonical_symbol("temp"),
          "packed record synthesizes canonical field symbols from schema table");
    CHECK(w_string_content_equal(w_wire_field_load(inst, canonical_symbol("rhs")),
                                 w_string("%b")) == W_TRUE,
          "w_wire_field_load resolves packed schema fields by symbol");

    /* Late field store past extra_cap=0 spills to sparse g_wire_overflow. */
    w_wire_field_store(inst, canonical_symbol("custom_meta"), w_int(42));
    w_wire_field_store(inst, canonical_symbol("custom_meta2"), w_string("hi"));
    CHECK(w_wire_field_count(inst) == 5, "overflow fields contribute to field count");
    CHECK(w_wire_field_load(inst, canonical_symbol("custom_meta")) == w_int(42),
          "overflow field loads back by symbol");
    CHECK(w_string_content_equal(w_wire_field_load(inst, canonical_symbol("custom_meta2")),
                                 w_string("hi")) == W_TRUE,
          "multiple overflow fields load back");
    CHECK(w_wire_field_symbol_at(inst, 3) == canonical_symbol("custom_meta") &&
          w_wire_field_value_at(inst, 3) == w_int(42) &&
          w_wire_field_symbol_at(inst, 4) == canonical_symbol("custom_meta2"),
          "ordinal field walk reaches overflow entries");
    /* Overwrite an existing overflow entry in place. */
    w_wire_field_store(inst, canonical_symbol("custom_meta"), w_int(99));
    CHECK(w_wire_field_count(inst) == 5 &&
          w_wire_field_load(inst, canonical_symbol("custom_meta")) == w_int(99),
          "updating existing overflow entry preserves count and stores new value");

    /* Clone preserves fixed + overflow fields independently. */
    WValue cloned = w_wire_clone(inst);
    CHECK(w_wire_field_count(cloned) == 5 &&
          w_wire_field_load(cloned, canonical_symbol("custom_meta")) == w_int(99) &&
          w_string_content_equal(w_wire_slot_load(cloned, 0), w_string("%a")) == W_TRUE,
          "w_wire_clone copies packed fixed and overflow fields");
    w_wire_field_store(cloned, canonical_symbol("custom_meta"), w_int(123));
    CHECK(w_wire_field_load(inst, canonical_symbol("custom_meta")) == w_int(99),
          "mutating cloned overflow field does not alias source record");

    /* Substitution on packed record updates scalar operands via schema bitmask. */
    WValue subst = w_hash_new();
    w_hash_set(subst, w_string("%a"), w_string("%x"));
    WValue rewritten = w_wire_apply_subst(inst, subst);
    CHECK(rewritten != inst &&
          w_string_content_equal(w_wire_slot_load(rewritten, 0), w_string("%x")) == W_TRUE &&
          w_string_content_equal(w_wire_slot_load(rewritten, 1), w_string("%b")) == W_TRUE &&
          w_wire_field_load(rewritten, canonical_symbol("custom_meta")) == w_int(99),
          "w_wire_apply_subst rewrites packed operands and preserves overflow");

    /* Binary cache round-trip preserves packed records + overflow entries. */
    char path[128];
    snprintf(path, sizeof(path), "/tmp/tungsten-packed-wire-test-%ld.twc", (long)getpid());
    WValue path_v = w_string(path);
    WValue root = w_hash_new();
    w_hash_set(root, canonical_symbol("inst"), inst);
    w_hash_set(root, canonical_symbol("rewritten"), rewritten);
    CHECK(w_core_cache_write(path_v, root) == W_TRUE, "packed WIRE cache writes");
    w_wire_store_reset(0);
    WValue loaded = w_core_cache_read(path_v);
    WValue l_inst = w_hash_get(loaded, canonical_symbol("inst"));
    WValue l_rewr = w_hash_get(loaded, canonical_symbol("rewritten"));
    CHECK(w_is_wire_extern(l_inst) == 1 && w_wire_kind_extern(l_inst) == 1 &&
          w_wire_field_count(l_inst) == 5 &&
          w_string_content_equal(w_wire_slot_load(l_inst, 0), w_string("%a")) == W_TRUE &&
          w_wire_field_load(l_inst, canonical_symbol("custom_meta")) == w_int(99) &&
          w_string_content_equal(w_wire_slot_load(l_rewr, 0), w_string("%x")) == W_TRUE,
          "packed WIRE cache restores fixed slots and overflow fields");
    unlink(path);
}

static void test_span_sidecar_and_compact_tier(void) {
    w_node_arena_reset();

    /* 1. Compact integer tier (0 arena words!) */
    uint32_t cur_before = g_node_arena.cursor;
    WValue c0 = w_ast_int_try_compact(w_int(0), W_NIL, W_NIL);
    WValue c42 = w_ast_int_try_compact(w_int(42), W_NIL, w_string("42"));
    WValue cn1 = w_ast_int_try_compact(w_int(-1), W_NIL, w_string("-1"));
    WValue cmax = w_ast_int_try_compact(w_int(W_INT38_MAX), W_NIL, w_string("137438953471"));
    WValue cmin = w_ast_int_try_compact(w_int(W_INT38_MIN), W_NIL, w_string("-137438953472"));
    CHECK(g_node_arena.cursor == cur_before,
          "compact int literals allocate zero words in g_node_arena");
    CHECK(w_is_node(c0) && !w_is_wire(c0) && (c0 & W_NODE_PREFIX_MASK) != 0 &&
          w_node_kind(c0) == 20,
          "nil-raw small int uses KIND_INT_COMPACT (20)");
    CHECK(w_is_node(c42) && !w_is_wire(c42) && (c42 & W_NODE_PREFIX_MASK) != 0 &&
          w_node_kind(c42) == 21,
          "canonical decimal small int uses KIND_INT_DEC (21)");
    CHECK(w_ast_kind(c0) == canonical_symbol("int") &&
          w_ast_kind(c42) == canonical_symbol("int"),
          "both compact int kinds report public kind :int");
    CHECK(w_ast_get(c0, canonical_symbol("value")) == w_int(0) &&
          w_ast_get(c0, canonical_symbol("raw")) == W_NIL,
          "KIND_INT_COMPACT preserves value=0 and raw=nil");
    CHECK(w_ast_get(c42, canonical_symbol("value")) == w_int(42) &&
          w_string_content_equal(w_ast_get(c42, canonical_symbol("raw")), w_string("42")) == W_TRUE &&
          w_ast_get(cn1, canonical_symbol("value")) == w_int(-1) &&
          w_string_content_equal(w_ast_get(cn1, canonical_symbol("raw")), w_string("-1")) == W_TRUE &&
          w_ast_get(cmax, canonical_symbol("value")) == w_int(W_INT38_MAX) &&
          w_string_content_equal(w_ast_get(cmax, canonical_symbol("raw")), w_string("137438953471")) == W_TRUE &&
          w_ast_get(cmin, canonical_symbol("value")) == w_int(W_INT38_MIN) &&
          w_string_content_equal(w_ast_get(cmin, canonical_symbol("raw")), w_string("-137438953472")) == W_TRUE,
          "KIND_INT_DEC sign-extends 38-bit boundaries and reconstructs decimal raw");
    CHECK(w_ast_int_try_compact(w_int(W_INT38_MAX + 1), W_NIL, W_NIL) == W_NIL &&
          w_ast_int_try_compact(w_int(W_INT38_MIN - 1), W_NIL, W_NIL) == W_NIL &&
          w_ast_int_try_compact(w_int(1000), W_NIL, w_string("1_000")) == W_NIL &&
          w_ast_int_try_compact(w_int(0), W_NIL, w_string("-0")) == W_NIL &&
          w_ast_int_try_compact(w_int(255), canonical_symbol("hex"), w_string("0xff")) == W_NIL,
          "out-of-range or non-canonical integers fall back cleanly to KIND_INT");

    /* 2. Span sidecar on Call (KIND_CALL = 43, shrunk from 6 words to 4 words!) */
    CHECK(W_AST_KIND_WIDTH[43] == 4 && W_AST_KIND_WIDTH[38] == 2 &&
          W_AST_KIND_WIDTH[95] == 1 && W_AST_KIND_WIDTH[78] == 5,
          "span-bearing AST kinds removed @loc and @loc_end from g_node_arena");
    uint32_t call_before = g_node_arena.cursor ? g_node_arena.cursor : 1u;
    WValue call = w_node_alloc(/*KIND_CALL=*/43, /*SC_8=*/2);
    CHECK(g_node_arena.cursor - call_before == 4,
          "Call allocates only 4 words (32 B) in g_node_arena");
    WValue loc_start = w_location_file_offset(7, 120);
    WValue loc_end = w_location_file_offset(7, 135);
    w_ast_span_set(call, loc_start, loc_end);
    CHECK(w_ast_get(call, canonical_symbol("loc")) == loc_start &&
          w_ast_get(call, canonical_symbol("loc_end")) == loc_end &&
          g_ast_store.span_table.span_count == 1 &&
          g_ast_store.span_table.ovf_count == 0,
          "FileOffset span packs losslessly into 64-bit cold sidecar slot");

    /* Mode-1 File line/col location spills losslessly to overflow table. */
    WValue raise_n = w_node_alloc(/*KIND_RAISE=*/95, /*SC_2=*/0);
    WValue lc_start = w_box_location_file(3, 42, 9);
    WValue lc_end = w_box_location_file(3, 42, 20);
    w_ast_span_set(raise_n, lc_start, lc_end);
    CHECK(w_ast_get(raise_n, canonical_symbol("loc")) == lc_start &&
          w_ast_get(raise_n, canonical_symbol("loc_end")) == lc_end &&
          g_ast_store.span_table.ovf_count == 1,
          "Line/col File mode location round-trips losslessly via span overflow");

    /* Clone copies span independently. */
    WValue call_clone = w_node_alloc(43, 2);
    w_ast_sparse_copy(call, call_clone);
    CHECK(w_ast_get(call_clone, canonical_symbol("loc")) == loc_start &&
          w_ast_get(call_clone, canonical_symbol("loc_end")) == loc_end,
          "w_ast_sparse_copy copies span sidecar to cloned AST node");
    WValue mutated_loc = w_location_file_offset(7, 500);
    w_ast_set(call_clone, canonical_symbol("loc"), mutated_loc);
    CHECK(w_ast_get(call, canonical_symbol("loc")) == loc_start &&
          w_ast_get(call_clone, canonical_symbol("loc")) == mutated_loc,
          "mutating cloned node loc does not affect original node");

    w_node_arena_reset();
    CHECK(g_ast_store.span_table.span_count == 0 &&
          g_ast_store.span_table.dirty_count == 0 &&
          g_ast_store.span_table.pool_count > 0,
          "w_node_arena_reset clears spans in O(dirty) and retains page pool");
}

static void test_body_widening_and_overflow(void) {
    w_node_arena_reset();

    /* 29-bit offset + 16-bit length round-trip */
    WValue max_packed = w_box_body(0x1FFFFFFFu, 65535u);
    CHECK(w_is_body(max_packed) &&
          w_unbox_body_offset(max_packed) == 0x1FFFFFFFu &&
          w_unbox_body_length(max_packed) == 65535u,
          "W_PACKED_BODY encodes 29-bit offset (536.8M slots) and 16-bit length (65535)");

    /* >= 65536-element BodyBuilder falls back gracefully to frozen WArray */
    WValue b = w_ast_body_builder_new(16);
    const int64_t huge_n = 70000;
    for (int64_t i = 0; i < huge_n; i++) {
        b = w_ast_body_builder_push(b, i, w_ast_int_try_compact(w_int(i), W_NIL, W_NIL));
    }
    WValue finished = w_ast_body_builder_finish(b, huge_n);
    CHECK(w_is_array(finished) && w_as_array(finished)->size == huge_n,
          "BodyBuilder with >= 65536 elements returns WArray without truncating");
    WValue refrozen = w_ast_freeze_if_array(finished);
    CHECK(w_is_array(refrozen) && w_as_array(refrozen)->size == huge_n,
          "w_ast_freeze_if_array preserves >= 65536-element WArray");
    WValue last_elt = w_as_array(refrozen)->slots[huge_n - 1];
    CHECK(w_is_node(last_elt) && w_ast_get(last_elt, canonical_symbol("value")) == w_int(huge_n - 1),
          "huge BodyBuilder WArray preserves trailing elements");
    w_node_arena_reset();
}

static void test_linearize_and_flat_slab_cache(void) {
    w_node_arena_reset();

    int64_t old_fid = w_loc_register_source_text(w_string("lin-old.w"), w_string("foo(42)\n"));
    int64_t new_fid = w_loc_register_source_text(w_string("lin-new.w"), w_string("foo(42)\n"));

    /* Allocate bottom-up (children BEFORE parents, mimicking recursive-descent parser):
     *   arg (compact int) -> call (slab) -> block (slab) -> program (slab) */
    WValue arg = w_ast_int_try_compact(w_int(42), W_NIL, w_string("42"));
    WValue recv = w_ast_intern_node(/*KIND_VAR=*/22, w_string("target_obj"));
    WValue args_arr = w_array_new_inline(65, 2);
    w_as_array(args_arr)->slots[0] = arg;
    w_as_array(args_arr)->slots[1] = w_ast_bool_cached(1);

    WValue call = w_node_alloc(/*KIND_CALL=*/43, /*SC_8=*/2);
    w_node_field_store(call, 0, recv);
    w_node_field_store(call, 1, w_string("compute_value"));
    w_node_field_store(call, 2, args_arr);
    w_node_field_store(call, 3, W_NIL);
    w_ast_span_set(call, w_location_file_offset((int)old_fid, 0),
                   w_location_file_offset((int)old_fid, 7));

    WValue body_arr = w_array_new_inline(65, 1);
    w_as_array(body_arr)->slots[0] = call;
    WValue block = w_node_alloc(/*KIND_BLOCK=*/38, /*SC_2=*/0);
    w_node_field_store(block, 0, w_array_new_inline(65, 0));
    w_node_field_store(block, 1, body_arr);
    w_ast_span_set(block, w_location_file_offset((int)old_fid, 0),
                   w_location_file_offset((int)old_fid, 7));

    WValue stmts = w_array_new_inline(65, 2);
    w_as_array(stmts)->slots[0] = block;
    /* Synthetic hash block ({node: :overflow_block, body: <packed_body>}) +
     * nested sparse W_PACKED_BODY (:type_constraints) and sparse-only AST node */
    WValue ovf_inner_call = w_node_alloc(/*KIND_CALL=*/43, /*SC_8=*/2);
    w_node_field_store(ovf_inner_call, 0, W_NIL);
    w_node_field_store(ovf_inner_call, 1, w_string("ovf_stmt"));
    w_node_field_store(ovf_inner_call, 2, w_array_new_inline(65, 0));
    w_node_field_store(ovf_inner_call, 3, W_NIL);
    WValue ovf_body_arr = w_array_new_inline(65, 1);
    w_as_array(ovf_body_arr)->slots[0] = ovf_inner_call;
    WValue ovf_hash = w_hash_new();
    w_hash_set(ovf_hash, canonical_symbol("node"), canonical_symbol("overflow_block"));
    w_hash_set(ovf_hash, canonical_symbol("body"), w_ast_freeze_if_array(ovf_body_arr));
    w_as_array(stmts)->slots[1] = ovf_hash;

    WValue sparse_only_node = w_node_alloc(/*KIND_RAISE=*/95, /*SC_2=*/0);
    w_node_field_store(sparse_only_node, 0, arg);
    WValue nested_allowed = w_array_new_inline(65, 2);
    w_as_array(nested_allowed)->slots[0] = canonical_symbol("i64");
    w_as_array(nested_allowed)->slots[1] = canonical_symbol("f64");
    WValue tc_pair = w_array_new_inline(65, 2);
    w_as_array(tc_pair)->slots[0] = w_string("T");
    w_as_array(tc_pair)->slots[1] = nested_allowed;
    WValue tc_outer = w_array_new_inline(65, 1);
    w_as_array(tc_outer)->slots[0] = tc_pair;

    WValue prog = w_node_alloc(/*KIND_PROGRAM=*/92, /*SC_2=*/0);
    w_node_field_store(prog, 0, stmts);
    w_ast_sparse_set(prog, (int64_t)canonical_symbol("source_path"), w_string("lin-old.w"));
    w_ast_sparse_set(block, (int64_t)canonical_symbol("type_constraints"), tc_outer);
    w_ast_sparse_set(block, (int64_t)canonical_symbol("typed_overload"), sparse_only_node);

    CHECK(w_node_offset(prog) > w_node_offset(block) &&
          w_node_offset(block) > w_node_offset(call),
          "bottom-up allocation places parents after children");

    /* Linearize in-memory store */
    WValue lin_prog = w_ast_store_linearize(prog);
    WValue lin_stmts = w_node_field_load(lin_prog, 0);
    WValue lin_block = w_body_arena_get(w_unbox_body_offset(lin_stmts), 0);
    WValue lin_ovf = w_body_arena_get(w_unbox_body_offset(lin_stmts), 1);
    WValue lin_ovf_body = w_hash_get(lin_ovf, canonical_symbol("body"));
    WValue lin_ovf_call = w_body_arena_get(w_unbox_body_offset(lin_ovf_body), 0);
    WValue lin_tc = w_ast_sparse_get(lin_block, (int64_t)canonical_symbol("type_constraints"));
    WValue lin_tc_pair = w_body_arena_get(w_unbox_body_offset(lin_tc), 0);
    WValue lin_tc_allowed = w_body_arena_get(w_unbox_body_offset(lin_tc_pair), 1);
    WValue lin_sparse_node = w_ast_sparse_get(lin_block, (int64_t)canonical_symbol("typed_overload"));
    WValue lin_bbody = w_node_field_load(lin_block, 1);
    WValue lin_call = w_body_arena_get(w_unbox_body_offset(lin_bbody), 0);
    CHECK(w_node_offset(lin_prog) < w_node_offset(lin_block) &&
          w_node_offset(lin_block) < w_node_offset(lin_call),
          "w_ast_store_linearize reorders arena into strict top-down pre-order");
    CHECK(w_string_content_equal(w_node_field_load(lin_ovf_call, 1), w_string("ovf_stmt")) == W_TRUE &&
          w_body_arena_get(w_unbox_body_offset(lin_tc_allowed), 0) == canonical_symbol("i64") &&
          w_body_arena_get(w_unbox_body_offset(lin_tc_allowed), 1) == canonical_symbol("f64") &&
          w_is_node(lin_sparse_node) && w_node_kind(lin_sparse_node) == 95 &&
          w_ast_get(w_node_field_load(lin_sparse_node, 0), canonical_symbol("value")) == w_int(42),
          "w_ast_store_linearize remaps WHash AST blocks, nested sparse bodies, and sparse-only AST nodes");
    CHECK(w_unbox_location_file_id(w_ast_get(lin_call, canonical_symbol("loc"))) == old_fid &&
          w_unbox_location_offset(w_ast_get(lin_call, canonical_symbol("loc_end"))) == 7 &&
          w_string_content_equal(w_ast_sparse_get(lin_prog, (int64_t)canonical_symbol("source_path")),
                                 w_string("lin-old.w")) == W_TRUE,
          "w_ast_store_linearize preserves spans and sparse metadata");

    /* Flat pre-order .twc slab round-trip + file_id rebase */
    char path[128];
    snprintf(path, sizeof(path), "/tmp/tungsten-ast-slab-test-%ld.twc", (long)getpid());
    WValue path_v = w_string(path);
    WValue entry = w_hash_new();
    w_hash_set(entry, canonical_symbol("ast"), lin_prog);
    CHECK(w_core_cache_write(path_v, entry) == W_TRUE, "flat AST slab cache writes");

    w_node_arena_reset();
    /* Pre-populate both node and body arenas so slab restore exercises non-zero
     * node_base AND non-zero body_base rebasing! */
    WValue pre_arr = w_array_new_inline(65, 2);
    w_as_array(pre_arr)->slots[0] = w_int(999);
    w_as_array(pre_arr)->slots[1] = w_int(888);
    WValue pre_prog = w_node_alloc(/*KIND_PROGRAM=*/92, /*SC_2=*/0);
    w_node_field_store(pre_prog, 0, pre_arr);

    WValue loaded = w_core_cache_read_rebase_locations(path_v, w_int(old_fid), w_int(new_fid));
    WValue r_prog = w_is_hash(loaded) ? w_hash_get(loaded, canonical_symbol("ast")) : W_NIL;
    CHECK(w_is_node(r_prog) && w_node_kind(r_prog) == 92, "flat AST slab restores Program");
    if (w_is_node(r_prog)) {
        WValue r_stmts = w_node_field_load(r_prog, 0);
        WValue r_block = w_body_arena_get(w_unbox_body_offset(r_stmts), 0);
        WValue r_bbody = w_node_field_load(r_block, 1);
        WValue r_call = w_body_arena_get(w_unbox_body_offset(r_bbody), 0);
        CHECK(w_node_offset(r_prog) < w_node_offset(r_block) &&
              w_node_offset(r_block) < w_node_offset(r_call),
              "flat AST slab restores nodes in contiguous pre-order");
        WValue r_loc = w_ast_get(r_call, canonical_symbol("loc"));
        WValue r_loc_end = w_ast_get(r_call, canonical_symbol("loc_end"));
        CHECK(w_unbox_location_file_id(r_loc) == new_fid &&
              w_unbox_location_offset(r_loc) == 0 &&
              w_unbox_location_file_id(r_loc_end) == new_fid &&
              w_unbox_location_offset(r_loc_end) == 7,
              "flat AST slab rebases both loc and loc_end file_ids in place");
        WValue r_args = w_node_field_load(r_call, 2);
        WValue r_arg0 = w_body_arena_get(w_unbox_body_offset(r_args), 0);
        WValue r_arg1 = w_body_arena_get(w_unbox_body_offset(r_args), 1);
        WValue r_recv = w_node_field_load(r_call, 0);
        CHECK(w_ast_get(r_arg0, canonical_symbol("value")) == w_int(42) &&
              w_node_kind(r_arg1) == 39 &&
              w_string_content_equal(w_ast_intern_str_of(r_recv), w_string("target_obj")) == W_TRUE &&
              w_string_content_equal(w_node_field_load(r_call, 1), w_string("compute_value")) == W_TRUE &&
              w_string_content_equal(w_ast_sparse_get(r_prog, (int64_t)canonical_symbol("source_path")),
                                     w_string("lin-old.w")) == W_TRUE,
              "flat AST slab restores compact ints, cached bools, interned vars, heap strings, and sparse metadata");
    }
    unlink(path);
    w_node_arena_reset();
}

int main(void) {
    test_init_state();
    test_alloc_roundtrip();
    test_kind_bits_max();
    test_realloc_doubling();
    test_reset();
    test_reuse_after_reset();
    test_wire_arena();
    test_wire_sequence();
    test_wire_builder_records();
    test_content_temp_map();
    test_core_graph_snapshot();
    test_wire_packed_and_overflow();
    test_span_sidecar_and_compact_tier();
    test_body_widening_and_overflow();
    test_linearize_and_flat_slab_cache();

    if (failures) {
        fprintf(stderr, "%d test(s) failed\n", failures);
        return 1;
    }
    printf("test_node_arena: PASS\n");
    return 0;
}
