# bin/tungsten -o /tmp/js-for-of --release languages/js/t/bench_for_of.w
# Run the binary with the default JIT. Each timed sample processes the
# equivalent of 12 million elements, excluding array creation and warmup.
use ../js

# Date.now normally has millisecond resolution. A count can finish in less.
JS_CLOCK_HOOK[0] = ->() clock() * ~1000.0

-> bench_for_of(name, body, checksum)
  r = js_new_realm(nil)
  begin
    warmup = <<~JS
      const a = Array.from({length:1000}, (_,i) => i);
      for (let i=0; i<60; i++) fold(a);
      function run() {
        let answer=0, t=Date.now();
        for (let j=0; j<12000; j++) answer+=fold(a);
        return [Date.now()-t, answer];
      }
    JS
    js_run_script("function fold(a){" + body + "}\n" + warmup, name)
    samples = []
    7.times ->
      pair = js_run_script("run()", name)
      raise "Incorrect [name] checksum" if js_to_string(pair[1]) != checksum
      samples.push(pair[0])
    << "[name]  [samples.sort[3].round(3)] ms median  checksum [checksum]"
  ensure
    js_gc_remove_realm(r)

bench_for_of("count", "let n=0; for(const v of a)n++; return n", "12000000")
bench_for_of("integer sum", "let s=0; for(const v of a)s=(s+v)|0; return s", "5994000000")
bench_for_of("number sum", "let s=0; for(const v of a)s+=v; return s", "5994000000")
