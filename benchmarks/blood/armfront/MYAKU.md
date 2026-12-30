# What Myaku offers Tungsten

[Nathan Flurry’s post](https://x.com/NathanFlurry/status/2137646869883040061) describes a research fork of Blood. I inspected [Myaku at 2e8fa07](https://github.com/NathanFlurry/myaku/tree/2e8fa07052d272ab35c534f3f31ec302281c2ceb). Its stack switching targets Linux x86-64. The measurements below of Tungsten use macOS ARM64.

## Reading the 37× claim

The [author’s benchmark](https://github.com/NathanFlurry/myaku/blob/2e8fa07052d272ab35c534f3f31ec302281c2ceb/BENCHMARKS.md) puts 10,000 clients behind an eight-core server with a 50 ms wait per request. Stock Blood 0.0.25 handled 4,991 requests/s and Myaku handled 185,150. At 100 clients the author reports no gain. Myaku ran a compute workload at 0.96 times the speed of the thread version. The fork is based on Blood 0.0.19.

Little’s law gives a useful check. At 254 simultaneous waits and 50 ms each, the ceiling from waiting alone is about 5,080 completions/s. At 10,000 simultaneous waits it is 200,000/s. Those bounds explain the size of the result without assuming any reduction in CPU time per request. The author’s 5.5 KB per waiting task includes a kernel estimate. Stack reservation, touched pages and kernel memory have different costs.

Tungsten already runs ordinary functions on stackful goroutines, swaps unwind state, parks on kqueue or epoll, and can run a pool of workers that steal work. Its [scheduler](../../../core/runtime/sched.w) also offers cooperative dispatch on the main thread. The question for Tungsten is where work stops making progress.

## A change that helped

In [Myaku’s event loop](https://github.com/NathanFlurry/myaku/blob/2e8fa07052d272ab35c534f3f31ec302281c2ceb/std/rt/fiber_io.blood#L200) a busy scheduler periodically checks readiness when no poller is covering it. Previously Tungsten polled sockets only after running out of work. A yielding task could keep the queue nonempty indefinitely.

The [loopback probe](socket_fairness.w) sends a datagram and yields up to 4,096 times. A second goroutine records the yield count when its receive returns. The [ten trials](fairness.csv) used the same work and loopback address for all three programs.

| Executable | Minimum yields | Median | Maximum |
|---|---:|---:|---:|
| Previous Clang | 4,096 | 4,096 | 4,096 |
| Current Clang | 191 | 255 | 319 |
| Current Cinder | 191 | 223 | 319 |

The [initial run](fairness-initial.csv) had medians of 127 for both new backends, with a range of 63 to 191. The previous Clang executable still took all 4,096 turns. The network stack can take several polls to make the packet visible. Each yield is one opportunity for the scheduler to run a different task. We did not measure throughput in this probe.

Tungsten checks for readiness without blocking every 64 dispatches while a socket wait is outstanding, sharing the existing worker queue cadence. It checks timeouts through the same wake logic as the idle path. The cooperative channel and mutex pump also polls when idle. A task that resumes on another worker clears its original worker’s pending count. With no waiters, the busy check adds no polling syscall. A task that never yields can still monopolize its executor.

The timed probe used an end-of-main drain with a separate quiet socket to collect results. The [regression test](../../../spec/core/udp_socket_fairness_spec.w) checks channel-driven dispatch, a one-worker pool and the final drain. It tests progress before the competitor finishes, avoiding a machine-dependent time threshold.

To repeat the progress check, compile the probe with the runtime under test and run it several times. The runtime and compiler must come from the same checkout. This requires loopback access.

```sh
work=$(mktemp -d)
for backend in cinder clang
do
  TUNGSTEN_BACKEND=$backend bin/tungsten --release -o "$work/$backend" benchmarks/blood/armfront/socket_fairness.w
  for trial in {1..10}
  do
    "$work/$backend"
  done
done
```

## Further work, in priority order

1. **Bound blocking I/O.** The [TCP connect path](../../../core/runtime/sched.w) and [network helpers](../../../core/runtime/net_tls_zstd.w) call getaddrinfo synchronously. Telling the GC a thread is blocked still leaves its scheduler occupied. Try a bounded resolver pool first, with separate capacity for filesystem jobs and a single completion that owns the result even after cancellation. [Myaku’s helper pools](https://github.com/NathanFlurry/myaku/blob/2e8fa07052d272ab35c534f3f31ec302281c2ceb/std/rt/fiber_block.blood) give a design to compare. Measure queue wait and tail latency while unrelated sockets stay busy.
2. **Audit migration in generated code.** A pointer to worker-local state may survive a suspension in a callee-saved register. The task can resume on a different worker. Audit thread-local address reuse across yielding calls in Cinder and LLVM, including indirect calls. Classify addresses as worker-local or task-owned, then force a steal between two reads in a test. Myaku checks [source, LLVM and linked instructions](https://github.com/NathanFlurry/myaku/blob/2e8fa07052d272ab35c534f3f31ec302281c2ceb/tools/fork/README.md). I have yet to reproduce a miscompile from this interaction.
3. **Add replayable scheduling tests.** Start with one worker, seed runnable-queue selection, record ready events and drive deadlines with a test clock. Exercise cancellation, descriptor reuse, concurrent close, and simultaneous readiness and timeout. Keep real multi-worker stress tests for races that replay on one worker cannot cover. [Myaku details](https://github.com/NathanFlurry/myaku/blob/2e8fa07052d272ab35c534f3f31ec302281c2ceb/DETAILS.md)
4. **Measure stack density before raising the cap.** Tungsten currently reserves 10,000 stack slots, each at least 512 KiB plus a guard page. The allocator and GC/debug registration logic both use that bound. Measure committed bytes per parked task, high-water stack use, start time and GC pauses before changing the arena. Myaku’s fixed 256 KiB stacks and much higher task counts on Linux give a useful experiment, with no guarantee of comparable macOS page costs.
