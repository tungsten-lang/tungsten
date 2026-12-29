#!/usr/bin/env python3
"""Exercise inspection, source provenance, and normal-emission parity."""
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/reports/optimization-report'
OUT.mkdir(parents=True, exist_ok=True)
source = OUT / 'fixture.w'
sentinel = OUT / 'must-not-execute'
sentinel.unlink(missing_ok=True)
(OUT / 'imported.w').write_text('''-> imported_loop(x) (f32[])
  x .* ~2.0 .+ ~1.0

imported_input = f32[10]
imported_result = imported_input .+ ~1.0
''')
source.write_text('''+ Box
  -> new(@value)
  -> size()
    @value

-> unknown(obj)
  obj.size()

-> convert(values)
  values ## f64[]

-> typed(a, b) (i64 i64) i64
  a + b

use imported

-> elementwise(n) (i64) i64
  x = f32[n]
  a = (x .* ~2.0) .+ ~1.0
  a = (a .* ~2.0) .+ ~1.0
  b = (x .* ~3.0) .+ ~1.0
  saved = b
  b = (x .* ~3.0) .+ ~2.0
  c = (x .* ~2.0).sin() .+ ~1.0
  d = (x .* ~4.0) .+ ~1.0 ## reuse
  e = x .+ ~2.0
  f = x.sin()
  g = f64[n]
  h = (x .+ g) .* ~2.0
  words = i64[n]
  j = (words .<< 1) .& 3
  k = x .+ words
  mixed = words .* ~2.0
  bits = x .| 1
  scalar = ~2.0 .+ x
  nested = (x .* ~2.0 .+ ~1.0) .- words
  p = i4[n]
  q = p .+ 2
  v = x
  v = (x .* ~3.0) .+ ~2.0
  w = f32[n]
  w = f32[n]
  w = (x .* ~2.0) .+ ~3.0
  r = f32[n]
  read = r.cos()
  r = (x .* ~2.0) .+ ~3.0
  j[0]

-> dynamic_input(xs)
  xs .+ 1

top = f32[1000]
result = (top .* ~2.0) .+ ~1.0
<< elementwise(10)
box = Box.new(3)
<< box.size()
write_file("''' + str(sentinel) + '''", "executed")
''')

def run(*args, env=None):
    p = subprocess.run([str(a) for a in args], cwd=ROOT, text=True,
                       capture_output=True, timeout=60, env=env)
    assert p.returncode == 0, p.stdout + p.stderr
    return p.stdout

lines = source.read_text().splitlines()

def check_decision(statement, operator, category, decision, reason):
    line = lines.index(statement) + 1
    column = statement.index(operator) + 1
    matches = [r for r in decisions if r['line'] == line and r['column'] == column
               and r['category'] == category]
    assert len(matches) == 1, (statement, matches)
    row = matches[0]
    assert (row['decision'], row['reason']) == (decision, reason), row
    assert row['target'] == operator, row
    assert row['explanation'] and row['suggestion'], row
    return row

previous = None
for verbosity in ([], ['--verbose'], ['-v']):
    report = json.loads(run(ROOT / 'bin/tungsten', '--optimizations-json', *verbosity, source,
                            env={**os.environ, 'TUNGSTEN_FRONTEND_DISK_CACHE_MIN_BYTES': '0'}))
    assert report['schema_version'] == 1
    assert report['phase'] == 'lowered_wire_before_mid_end'
    rows = report['sites']
    assert all(Path(r['file']).resolve() == source for r in rows)
    assert any(r['function'] == 'unknown' and r['category'] == 'dynamic_dispatch'
               and r['target'] == 'size' and r['line'] == 7 for r in rows), rows
    assert any(r['category'] == 'guarded_dispatch' and r['target'] == 'size' for r in rows)
    assert any(r['function'] == 'convert' and r['category'] == 'array_conversion' for r in rows)
    assert not any(r['function'] == 'typed' and r['category'] == 'generic_arithmetic' for r in rows)
    assert not sentinel.exists(), 'inspection executed source code'
    decisions = [r for r in rows if 'decision' in r]
    if previous is not None:
        assert decisions == previous, 'decisions changed with verbosity or a warm parse cache'
    previous = decisions

assert {r['function'] for r in decisions} == {'elementwise', 'dynamic_input', '<entry>'}
assert all(r['destination'] != 'imported_result' for r in decisions)
for stmt, operator, reason in [
        ('  e = x .+ ~2.0', '.+', 'single_operator'),
        ('  k = x .+ words', '.+', 'mixed_arrays'),
        ('  mixed = words .* ~2.0', '.*', 'integer_float_scalar'),
        ('  bits = x .| 1', '.|', 'float_bitwise'),
        ('  scalar = ~2.0 .+ x', '.+', 'scalar_lhs'),
        ('  q = p .+ 2', '.+', 'unsupported_dtype'),
        ('  xs .+ 1', '.+', 'unknown_type')]:
    row = check_decision(stmt, operator, 'fusion', 'declined', reason)
    assert [r for r in decisions if r['line'] == row['line']] == [row], row
nested = '  nested = (x .* ~2.0 .+ ~1.0) .- words'
outer = check_decision(nested, '.-', 'fusion', 'declined', 'mixed_arrays')
inner = check_decision(nested, '.+', 'fusion', 'applied', 'fused')
assert outer['destination'] == 'nested' and inner['destination'] is None
check_decision(nested, '.+', 'buffer_reuse', 'declined', 'no_destination')
check_decision('  a = (x .* ~2.0) .+ ~1.0', '.+', 'fusion', 'applied', 'fused')
check_decision('  a = (x .* ~2.0) .+ ~1.0', '.+', 'buffer_reuse', 'declined', 'first_assignment')
check_decision('  a = (a .* ~2.0) .+ ~1.0', '.+', 'buffer_reuse', 'guarded', 'unique_destination')
alias = check_decision('  b = (x .* ~3.0) .+ ~2.0', '.+', 'buffer_reuse', 'declined', 'possible_alias')
assert alias['destination'] == 'b' and alias['location_kind'] == 'operator'
check_decision('  d = (x .* ~4.0) .+ ~1.0 ## reuse', '.+', 'buffer_reuse', 'applied', 'explicit_reuse')
check_decision('  v = (x .* ~3.0) .+ ~2.0', '.+', 'buffer_reuse', 'declined', 'no_fresh_seed')
check_decision('  w = (x .* ~2.0) .+ ~3.0', '.+', 'buffer_reuse', 'declined', 'unsupported_update')
check_decision('  r = (x .* ~2.0) .+ ~3.0', '.+', 'buffer_reuse', 'declined', 'unsafe_receiver')
check_decision('result = (top .* ~2.0) .+ ~1.0', '.+', 'buffer_reuse', 'declined', 'top_level')
check_decision('result = (top .* ~2.0) .+ ~1.0', '.+', 'gpu_dispatch', 'guarded', 'runtime_dispatch')
check_decision('  h = (x .+ g) .* ~2.0', '.*', 'gpu_dispatch', 'declined', 'non_f32_input')
check_decision('  j = (words .<< 1) .& 3', '.&', 'gpu_dispatch', 'declined', 'non_f32_output')
check_decision('  c = (x .* ~2.0).sin() .+ ~1.0', '.+', 'gpu_dispatch', 'declined', 'libm_promotes_f64')
math = check_decision('  f = x.sin()', 'sin', 'gpu_dispatch', 'declined', 'libm_promotes_f64')
assert math['location_kind'] == 'call' and 'sin()' in math['explanation']
text = run(ROOT / 'bin/tungsten', '--optimizations', source)
assert 'Static sites are not measured hotspots' in text and 'dynamic_dispatch' in text
for row in decisions:
    label = f"{row['category']} {row['decision']} ({row['reason']})"
    assert label in text and row['explanation'] in text, row
    if row['decision'] == 'declined':
        assert row['suggestion'] in text, row
assert text.count(f"{source}:{alias['line']}:{alias['column']}  elementwise  .+ -> b") == 1

# Compare with the ordinary WIRE path, excluding the imported loop and main.
wire = run(ROOT / 'bin/tungsten', '--wire', source)
body = wire.split('function __w_elementwise__', 1)[1].split('\nfunction ', 1)[0]
reasons = [r['reason'] for r in decisions if r['function'] == 'elementwise']
assert body.count('@w_fused_gpu_run ') == reasons.count('runtime_dispatch')
assert body.count('@w_fused_out_reuse_value_or_new ') == reasons.count('unique_destination')
assert body.count('call_fused_out_reuse ') == reasons.count('explicit_reuse')
assert not sentinel.exists()
# Compare the same source tree and keep cache warmth from changing the
# order of declarations or which library functions reach the emitter.
compare_env = {**os.environ, 'TUNGSTEN_ROOT': str(ROOT), 'TUNGSTEN_INCREMENTAL': '0'}
for label, compiler in [('before', ROOT / 'build/reports/compiler-baseline'),
                        ('after', ROOT / 'bin/tungsten-compiler')]:
    run(compiler, 'compile', source, '--out', OUT / label, '--emit-ll', '--no-lto',
        env={**compare_env, 'TUNGSTEN_LL_PATH': str(OUT / (label + '.ll'))})
assert (OUT / 'before.ll').read_bytes() == (OUT / 'after.ll').read_bytes()
assert (OUT / 'before.sidemap').read_bytes() == (OUT / 'after.sidemap').read_bytes()
assert not sentinel.exists()
(OUT / 'result.json').write_text(json.dumps(report, indent=2) + '\n')
print('PASS: lowering costs, fusion/reuse/GPU decisions, provenance, no execution, LLVM/sidemap identity')
