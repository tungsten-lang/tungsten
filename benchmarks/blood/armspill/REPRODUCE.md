# Reproducing the M3 Max run

Use the [release program layout](../armreuse/REPRODUCE.md) and the [execution commands](../armfront/REPRODUCE.md#execution) through the cold increment controls. Run from the repository root. Use the archived armfront binaries for `prior`, armmir for `armmir`, and use a separate directory for `current`. See [binary hashes](binaries.csv). This comparison needs the actual earlier releases. Building HEAD alone will not reconstruct the earlier worktree.

Build with `bin/tungsten build --strict --release --no-bits` and check for matching stage IR. Build benchmark programs separately on each backend with `TUNGSTEN_INCREMENTAL=0` and `--release`. Retain `match.ll` from Cinder and its `w.map`. The launchers use the same Blood programs across releases. The [30-round confirmation](confirm.csv) uses the filter in armfront. The [additional 30 rounds](rechecks.csv) cover noisy arithmetic and append results. The 120 main arithmetic and general cases, flow and literal drivers, repeat counts, balanced launch controls, resident buffer runs and divisor runs follow the linked setup.

```sh
out=benchmarks/blood/armspill
work=$(mktemp -d)
export BASELINE="$prior" DISPATCH_BASELINE="$prior" BASELINE_LLVM=1
run="$current/benchmarks/blood/run.rb"
FILTER='^(rem-1024-63|rem-65536-32768|mul-65536-65536|mul-32768-32768|square-65536-65536|append|add-1024-1024)$' \
  RUNS=30 MS=14 ruby "$run" > "$work/rechecks.csv"
ruby "$out/check_division.rb" "$current"
ruby "$out/division.rb" "$armmir" "$prior" "$current" > "$work/division.csv"
ruby "$out/prefixes.rb" "$prior" "$current" > "$work/prefixes.csv"
ruby benchmarks/blood/armfront/cold.rb "$prior" "$current" > "$work/cold-components.csv"
```

[Prefix samples](prefixes.csv) record the Ruby seed, the four top-word estimate errors in input order and the program order. Each block of 24 rounds uses all permutations. The two long division drivers exceed the shared driver's large-operand allocation cap and include only Tungsten. Each invocation checks the aggregate against Ruby. The [boundary checker](check_division.rb) also compares complete quotients.

For [placement](placement.csv), create a private Cinder source copy as in the [armfront experiment](../armfront/REPRODUCE.md#placement-controls). Override only `limit = @page_fit` in `layout_text`, using `env("MAX_PAD").to_i()`. Keep the 1/64 cumulative budget. Build that linker and compile the same release `match.ll` at limits 4096, 12288 and 0. Verify the 4096 map matches the release map. Pass the prior binary, release binary and those three experimental binaries in that order to [placement.rb](../armfront/placement.rb). The header in the saved file names the variants.

## Scheduling and native tests

Use a checkout or snapshot of the immediate pre-change runtime for `prior_source`. [resolver.rb](resolver.rb) copies only `core/runtime/sched.w` and `core/runtime/net_tls_zstd.w` from it into one private build, uses the current runtime for the other and substitutes the same delay in both. The test never modifies the checkout or system DNS.

```sh
ruby "$out/resolver.rb" "$prior_source" > "$work/resolver.csv"
for backend in clang cinder
do
  TUNGSTEN_BACKEND=$backend ruby scripts/test-worker-cache.rb
  for group in numeric/bigint_div_prefix core/scheduler_replay core/dns_park core/udp_socket_fairness
  do
    TUNGSTEN_BACKEND=$backend bin/tungsten --release "spec/${group}_spec.w"
  done
done
bin/tungsten run --interpret spec/numeric/bigint_div_prefix_spec.w
bin/tungsten --ruby spec/numeric/bigint_div_prefix_spec.w
bin/tungsten --release bits/tungsten-cinder/spec/large_slots_spec.w
bin/tungsten --release bits/tungsten-cinder/spec/runtime_import_spec.w
ruby scripts/test-cinder-reuse.rb
bash scripts/test-clang-dispatch-order.sh
```

The [summary](summary.rb) validates the saved rows in its own directory. The [assembly comparison](gaps.py) uses the earlier study's workload mapping and finds the new division symbol in the release IR. Use a directory holding the five main timing files for its second argument.

```sh
ruby "$out/summary.rb" > "$work/MEASUREMENTS.md"
python3 -B "$out/gaps.py" "$current" "$out"
```

## Extra controls

The second byte run repeats the five short single and paired sets and one long single set. The second resident run repeats the three balanced 40-round blocks and checks the binary hashes. The [addition layout driver](add-placement.rb) takes six executable paths. In order these are the prior Cinder release, the preliminary release with a serial correction loop, the final release, a private copy of the final IR using that earlier loop, and the final IR relinked with limits 12288 and 0. For the loop variant replace only the instructions after the borrow branch through the label before the residual check with the following body. Keep the incoming branch and all subsequent instructions.

```asm
1:
  adds x13, x13, x9
  sub x10, x10, #1
  b.lo 1b
2:
```

The two early binaries and the current pair have other differences in code layout. Only the last three controls use the same compiler input as the current release apart from the specified change. The [variant hashes](variants.csv) identify the trial binaries. Each addition sample uses 1,024-bit inputs. Each division sample divides 16,384 bits by 16,352 bits.
