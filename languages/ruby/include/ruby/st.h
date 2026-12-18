#pragma once
#include <stdint.h>
#include <stdlib.h>
typedef uintptr_t st_data_t;
typedef uintptr_t st_index_t;
enum st_retval { ST_CONTINUE, ST_STOP, ST_DELETE, ST_CHECK, ST_REPLACE };

/* Numeric tables retain insertion order. Indices are one-based, leaving
 * a zero bucket as the end of a linear probe chain. */
typedef struct {
    st_data_t key, value;
    int live;
} st_entry;
typedef struct st_table {
    st_index_t num_entries, used, capacity;
    st_index_t *index;
    st_entry *entries;
} st_table;

static inline st_table *st_init_numtable_with_size(st_index_t n) {
    st_index_t capacity = 8;
    if (n > SIZE_MAX / (4 * sizeof(st_entry))) return NULL;
    while (capacity / 2 < n) capacity *= 2;
    st_table *t = (st_table *)calloc(1, sizeof(*t));
    if (!t) return NULL;
    t->capacity = capacity;
    t->entries = (st_entry *)calloc(capacity / 2, sizeof(st_entry));
    t->index = (st_index_t *)calloc(capacity, sizeof(st_index_t));
    if (!t->entries || !t->index) {
        free(t->entries);
        free(t->index);
        free(t);
        return NULL;
    }
    return t;
}
static inline st_table *st_init_numtable(void) { return st_init_numtable_with_size(0); }
static inline void st_free_table(st_table *t) {
    free(t->entries);
    free(t->index);
    free(t);
}
static inline st_index_t st_num_slot(const st_table *t, st_data_t key) {
    st_index_t slot = ((key ^ (key >> 32)) * UINT64_C(0x9e3779b97f4a7c15)) & (t->capacity - 1);
    while (t->index[slot]) {
        const st_entry *entry = &t->entries[t->index[slot] - 1];
        if (entry->live && entry->key == key) break;
        slot = (slot + 1) & (t->capacity - 1);
    }
    return slot;
}
static inline int st_lookup(const st_table *t, st_data_t key, st_data_t *result) {
    st_index_t i = t->index[st_num_slot(t, key)];
    if (i && result) *result = t->entries[i - 1].value;
    return i != 0;
}
static inline int st_insert(st_table *t, st_data_t key, st_data_t value) {
    st_index_t slot = st_num_slot(t, key);
    if (t->index[slot]) {
        t->entries[t->index[slot] - 1].value = value;
        return 1;
    }
    if (t->used == t->capacity / 2) {
        st_table *next = st_init_numtable_with_size(t->num_entries + 1);
        if (!next) return -1;
        for (st_index_t i = 0; i < t->used; i++) {
            st_entry e = t->entries[i];
            if (e.live) st_insert(next, e.key, e.value);
        }
        free(t->index);
        free(t->entries);
        *t = *next;
        free(next);
        slot = st_num_slot(t, key);
    }
    st_entry entry = { key, value, 1 };
    t->entries[t->used] = entry;
    t->index[slot] = ++t->used;
    t->num_entries++;
    return 0;
}
static inline int st_delete(st_table *t, st_data_t *key, st_data_t *result) {
    st_index_t i = t->index[st_num_slot(t, *key)];
    if (!i) return 0;
    st_entry *entry = &t->entries[i - 1];
    if (result) *result = entry->value;
    entry->live = 0;
    t->num_entries--;
    return 1;
}
static inline int st_foreach(st_table *t, int (*fn)(st_data_t, st_data_t, st_data_t), st_data_t arg) {
    for (st_index_t i = 0; i < t->used; i++) {
        st_entry e = t->entries[i];
        if (!e.live) continue;
        int action = fn(e.key, e.value, arg);
        if (action == ST_STOP) break;
        if (action == ST_DELETE) st_delete(t, &e.key, NULL);
    }
    return 0;
}
