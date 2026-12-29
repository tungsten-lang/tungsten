// Linked only into a budget test. Snapshots stay on the stack of each
// invocation. Aggregate once per symbol so a hot loop cannot flood stderr.
#include <inttypes.h>
#include <stdatomic.h>
#include <stdio.h>

typedef struct {
    _Atomic uint64_t calls, allocations, copies;
} Sample;

static Sample samples[TW_BUDGET_COUNT];
static _Thread_local uint64_t allocations, copies;

void tw_budget_alloc(void) { ++allocations; }
void tw_budget_copy(void) { ++copies; }
uint64_t tw_budget_allocations(void) { return allocations; }
uint64_t tw_budget_copies(void) { return copies; }

static void maximum(_Atomic uint64_t *dest, uint64_t value) {
    uint64_t old = atomic_load(dest);
    while (value > old && !atomic_compare_exchange_weak(dest, &old, value)) {}
}

void tw_budget_return(uint64_t id, uint64_t a, uint64_t c) {
    Sample *s = &samples[id];
    maximum(&s->allocations, allocations - a);
    maximum(&s->copies, copies - c);
    atomic_fetch_add(&s->calls, 1);
}

__attribute__((destructor)) static void report_budgets(void) {
    for (uint64_t id = 0; id < TW_BUDGET_COUNT; ++id) {
        Sample *s = &samples[id];
        if (atomic_load(&s->calls))
            fprintf(stderr, "TW_BUDGET %" PRIu64 " %" PRIu64 " %" PRIu64 " %" PRIu64 "\n",
                    id, atomic_load(&s->calls), atomic_load(&s->allocations), atomic_load(&s->copies));
    }
}
