# Testing allocation and copy budgets

Declare an upper bound on each **invocation** of a function or method. Put
the comments immediately above its definition in the test entry file.
An omitted budget leaves that counter unrestricted. An integer sets a limit
and `none` means zero.

```tungsten
## allocations: none
## copies: none
-> scale(x) (i64) i64
  x * 3

raise "wrong result" if scale(4) != 12
```

Run the test with `ruby scripts/budgets/check.rb path/to/test.w`. Arguments
after the path go to the program. For an executable example, run the two
commands below. The first succeeds. The second exercises a nested call
that exceeds both limits and must fail.

```sh
ruby scripts/budgets/check.rb scripts/budgets/fixture.w
ruby scripts/budgets/check.rb scripts/budgets/fixture.w fail
```

Only the runner inserts probes. It uses the installed compiler, its source
map and the host LLVM toolchain to build a temporary program and runtime.
Production binaries contain no counters, checks or new branches. WIRE
inlining is disabled for these tests so the runner can identify function
boundaries. Use regular release binaries for performance measurements.

- Each counter covers the current thread, including nested calls. A normal
  return checks the difference from entry. A declaration with no completed
  call fails the test. Calls that unwind through exceptions have no return
  check. The runner reports the maximum for each counter independently.
- An allocation counts a request to malloc, calloc, realloc, aligned_alloc
  or posix_memalign in emitted IR. A hit in an existing pool or stack
  scratch uses no heap allocation. This does not count live objects or bytes.
- A copy counts a memcpy or memmove operation, including LLVM intrinsics.
  Counts represent requests before LLVM optimization, including a request of
  length zero. Element stores, hand-written copy loops, implicit realloc
  movement and operations internal to external libraries are outside scope.
- Only functions mapped to the supplied file are checked. A missing source
  mapping, an unused declaration or a failing test program fails the run.
  The interpreter and Ruby implementation read these declarations as comments.
