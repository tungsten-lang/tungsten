# tungsten-json

Drop-in faster `JSON.parse` for Tungsten, and JSON lexers built on a 16-byte
SIMD structural classifier (simdjson stage-1 algorithm).

## What it provides

- **A `+ JSON` override** that conforms to the JSON contract in
  `core/json.w`: the same grammar, errors and call sites. It parses with
  core's loop and changes one thing: a short fraction such as `0.25` is a
  Float, where core makes an exact Decimal.

- **`bits/tungsten-json/lib/lexer{,16,32,_simd}.w`** — Tungsten lexer
  drivers for the per-character (NEON-helpers) and 16-byte SIMD
  classifier paths. These are *copies* of `languages/json/lexer*.w`
  kept in sync as the production-intended source. The originals in
  `languages/json/` remain as a reference / playground for experimenting
  with new variants without touching the bit.

- **`bits/tungsten-json/runtime/json_simd.c`** — the C implementation of
  the SIMD classifier (NEON intrinsics, `vmull_p64` PMULL prefix-XOR,
  simdjson's escape detection bit math). Currently included from core
  `runtime/runtime.c` until per-bit runtime archives land.

- **`bits/tungsten-json/benchmarks/`** — single-thread and parallel
  benchmark drivers, plus `comparison/` for head-to-head benches against
  simdjson and jq.

- **`bits/tungsten-json/spec/`** — contract tests that run this bit's
  `JSON.parse` through the same cases as core's.

## Performance

Lexing only (no value tree), on a 205 MB pretty-printed JSON file (Apple M3
Max), with a full core `JSON.parse` for scale:

```
                              MB/s
─────────────────────────     ──────
core JSON.parse (full tree)   ~280
lexer32.w (Tungsten)          1980
SIMD classifier               4681
simdjson stage 1              5755
```

Parallel peak: 37 GB/s at 16 goroutines (vs simdjson's 60 GB/s).

See [doc/articles/simd-classifier-from-scratch.md](../../doc/articles/simd-classifier-from-scratch.md)
for the full implementation walkthrough and benchmark numbers.

## Usage

```tungsten
use json
use tungsten-json    # loading the bit installs the override

result = JSON.parse(File.read("big.json"))
```

The override is automatic when the bit is loaded. Code that doesn't
load `tungsten-json` continues to use the default in `core/json.w`.

## License

MIT. Reimplements simdjson's algorithms (find_escaped, prefix_xor,
to_bitmask) — simdjson is dual-licensed Apache 2.0 / MIT, used here
under MIT. See <https://github.com/simdjson/simdjson> for the original.
