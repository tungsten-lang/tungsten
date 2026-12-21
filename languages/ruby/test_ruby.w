# languages/ruby/test_ruby.w — Comprehensive test suite for Tungsten's Ruby 3.4 / 4.0 engine.

use core/ruby

PASS = [0]
FAIL = [0]

-> check(name, cond)
  if cond
    PASS[0] += 1
  else
    FAIL[0] += 1
    << "FAIL: " + name

-> check_eval(name, src, want, vm = nil)
  begin
    got = Ruby.eval(src, vm)
    if got == want
      PASS[0] += 1
    else
      FAIL[0] += 1
      << "FAIL " + name + ": got=" + got.to_s + " want=" + want.to_s
  rescue e
    FAIL[0] += 1
    << "ERR  " + name + ": " + e.to_s

# --- 1. Tungsten AST mapping & superset extension detection ---
ast_basic = Ruby.to_tungsten_ast('def add(a, b) = a + b')
check("ast maps to KIND_PROGRAM", ast_basic[:tungsten_kind] == "KIND_PROGRAM")
check("ast basic method maps directly (0 extensions)", Ruby.ast_extensions('def add(a, b) = a + b').size == 0)
check("complex, const_path, lambda, case_in, alias map natively to Tungsten AST (0 extensions)",
      Ruby.ast_extensions('f = ->(x) { A::B; 1 + 2i; case x in [a, *b]; a; end }').size == 0)
exts = Ruby.ast_extensions('class << self; def hi; while false; redo; end; defined?(x); end; end')
check("ast detects minimal true extensions (EXT_SINGLETON_CLASS, EXT_REDO, EXT_DEFINED)",
      exts.include?("EXT_SINGLETON_CLASS") && exts.include?("EXT_REDO") && exts.include?("EXT_DEFINED"))

check_eval("reject a jump outside a block or loop", 'begin; eval("def hi; redo; end"); rescue SyntaxError; :ok.to_s; end', "ok")
check_eval("break exits the literal call", 'def a; [1].each { yield }; 0; end; def b(&blk); a(&blk); 1; end; b { break 42 }', 42)
check_eval("repeated assignment targets", 'a, _, _ = [1,2,3]; [a,_]', [1,3])
check_eval("begin loop tests after first pass", 'i = 0; begin; i += 1; end until true; i', 1)
check_eval("recursive argument windows", 'def f(n,s); return s if n<=0; f(n-1,s+n); end; [f(4,3),f(0,7),f(2,-1)]', [13,7,2])
check_eval("fresh registers after conditional assignment", 'def g(n); x=n if n>=0; x||8; end; [g(3),g(-1),g(0)]', [3,8,0])
check_eval("pre-test and post-test", 'def f(n); i=0; while i<n; i+=1; end; j=0; begin; j+=1; end while j<n; [i,j]; end; [f(0),f(3)]', [[0,1],[3,3]])
check_eval("until and next", 'def f(n); i=n; s=0; until i<=0; i-=1; next if i==2; s+=i; end; s; end; [f(0),f(5)]', [0,8])
check_eval("break result and loop exit", 'def f(n); i=0; x=while i<=n; i+=1; break i if i==3; end; [x,i]; end; [f(1),f(4)]', [[nil,2],[3,3]])
check_eval("local on both sides", 'def f(x); a=x+(x=7); b=x<(x=9); x+=(x=3); [a,b,x]; end; f(2)', [9,true,12])
check_eval("saved receiver and index", 'def f(a,b); i=0; old=a; a[i]=(a=b; i=1; 9); [old,a,i]; end; f([1,2],[3,4])', [[9,2],[3,4],1])
check_eval("overridden comparison", 'class Stop; def initialize; @n=0; end; def <(v); @n+=1; @n<=v ? 0 : nil; end; end; def f(s); n=0; while s<3; n+=1; end; n; end; f(Stop.new)', 3)
check_eval("nested loops", 'def f(n); i=0; s=0; while i<n; i+=1; j=0; begin; j+=1; next if j==1; s+=j; end until j==3; end; s; end; f(3)', 15)
check_eval("conditional fallback", 'def f(x); if x; 3; end; end; [f(0),f(nil),f(false)]', [3,nil,nil])

# --- 2. Numerics: floor division, modulo, BigInt, Rational, Complex ---
check_eval("numeric prefixes and radices", '["0d12_3".to_i,"-0xff".to_i(0),"zZ".to_i(36),"010".to_i,"010".to_i(0),"0b11".oct,"1f".hex]', [123,-255,1295,10,8,3,31])
check_eval("strict versus prefix conversion", 'def f(s); [s.to_i,Integer(s,10,exception:false)]; end; [f("1__2"),f("42_"),f(" +0d15 \n"),f("123\x00junk"),f(" -")]', [[1,nil],[42,nil],[15,15],[123,nil],[0,nil]])
check_eval("long hex conversion", 'n="0xFFFF_FFFF_ffff_ffff_ffff"; [Integer(n),n.to_i(0),("-"+n).hex]', [1208925819614629174706175,1208925819614629174706175,-1208925819614629174706175])
check_eval("many decimal digits", 'def f(s); s.to_i; end; n=10**120+23; [f(n.to_s)==n, Integer("-"+n.to_s)==-n]', [true,true])
check_eval("int arithmetic", '1 + 2 * 3 ** 2', 19)
check_eval("ruby floor division -7 / 2 == -4", '-7 / 2', -4)
check_eval("ruby modulo -7 % 2 == 1", '-7 % 2', 1)
check_eval("ruby divmod", '(-7).divmod(2)', [-4, 1])
check_eval("bigint 2**100", '(2 ** 100).to_s', "1267650600228229401496703205376")
check_eval("rational 1/3r + 1/6r == 1/2r", '(Rational(1, 3) + Rational(1, 6)).to_s', "1/2")
check_eval("rational literal 1r / 3 + 1r / 6", '(1r / 3 + 1r / 6).to_s', "1/2")
check_eval("complex (2+3i) * (4-5i) == 23+2i", '((2 + 3i) * (4 - 5i)).to_s', "23+2i")
check_eval("rational modulo remains exact", '(Rational(11, 7) % Rational(1, 4)).to_s', "1/14")
check_eval("rational half even", 'Rational(-5, 2).round(half: :even)', -2)
check_eval("complex division preserves fractions", '(Complex(5, 9) / 2).to_s', "5/2+9/2i")
check_eval("complex literal from string", '"-2/3+5i".to_c.to_s', "-2/3+5i")
check_eval("integer pow mod", '2.pow(10, 1000)', 24)
check_eval("integer gcd & lcm", '[12.gcd(18), 12.lcm(18)]', [6, 36])

# --- 3. Mutable Strings, Encodings, frozen_string_literal, Interpolation, Heredocs ---
check_eval('mutable string << and []=', 's = "hello"; s << " world"; s[0] = "H"; s', "Hello world")
check_eval("string interpolation", 'x = 6; y = 7; "#{x} * #{y} = #{x * y}"', "6 * 7 = 42")
check_eval("string encoding UTF-8 -> BINARY", 's = "abc"; s.force_encoding("ASCII-8BIT"); s.encoding.to_s', "ASCII-8BIT")
check_eval("Ruby 4 undump permits ASCII hex with Unicode", "\"x\\0é\".dump.undump.bytes", [120, 0, 195, 169])
check_eval("frozen_string_literal raises FrozenError", "# frozen_string_literal: true\nbegin\n  s = \"hi\"\n  s << \"!\"\n  \"no\"\nrescue FrozenError\n  \"frozen\"\nend", "frozen")
check_eval("squiggly heredoc", "s = <<~TXT\n    hello\n    world\n  TXT\ns", "hello\nworld\n")
check_eval("printf % formatting", '"%04d %.2f %s" % [42, 3.14159, "ok"]', "0042 3.14 ok")

# --- 4. Regexp, MatchData, Named Captures, $~/$1..$9 ---
check_eval("regex =~ and $1/$2", '"2026-11-25" =~ /(\d{4})-(\d{2})-(\d{2})/; [$1, $2, $3]', ["2026", "11", "25"])
check_eval("regex named captures bind locals on literal =~", '/(?<year>\d{4})-(?<month>\d{2})/ =~ "Date: 2026-11"; [year, month]', ["2026", "11"])
check_eval("MatchData named_captures & pre/post", 'm = "hello 42 world".match(/(?<num>\d+)/); [m[:num], m.pre_match, m.post_match]', ["42", "hello ", " world"])
check_eval("string gsub with backreference", '"foo-bar".gsub(/(\w+)-(\w+)/, "\\2_\\1")', "bar_foo")
check_eval("string scan", '"a1b22c333".scan(/\d+/)', ["1", "22", "333"])

check_eval("regexp conditional is exclusive", 'r = /^(?<a>x)?(?(<a>)T|F)$/; %w[xT F xF T].map { |s| r.match?(s) }', [true, true, false, false])
check_eval("regexp class intersection", '/[a-z&&[^c-e]]+/.match("cdxyz").to_a', ["xyz"])
check_eval("regexp scoped character modes", '/(?a:[[:alpha:]]+)(?u:\w+)/.match("a\u3042").to_a', ["aあ"])
check_eval("regexp numeric and octal references", '[/\10()/.match?("\b"), /(x)\k<-1>/.match?("xx")]', [true, true])
check_eval("regexp repeated ranges", '[/a{2}?/.match("a")[0], /a{,3}/.match("aaaa")[0]]', ["", "aaa"])
check_eval("regexp absent expression", '"food".scan(/(?~foo)/)', ["fo", "od", ""])
check_eval("regexp recursive capture scope", 'r = /\A(?<r>(?:(?<ch>.)\g<r>\k<ch-0>)?)\z/; [r.match?("deed"), r.match?("deee")]', [true, false])

# --- 5. Ruby 3.4/4.0 Blocks, it, _1, &:sym, Proc, Lambda, Non-local Return ---
check_eval("Ruby 3.4 `it` block param", '[1, 2, 3, 4].map { it * it }', [1, 4, 9, 16])
check_eval("numbered params _1 _2", '[[1, 2], [3, 4]].map { _1 + _2 }', [3, 7])
check_eval("Symbol#to_proc &:upcase", '%w[a b c].map(&:upcase)', ["A", "B", "C"])
check_eval("stabby lambda & currying", 'add = ->(a, b, c) { a + b + c }; cur = add.curry; cur.(1).(2).(3)', 6)
check("non-local return from block vs local return from lambda", Ruby.eval('
def test_block
  [1, 2, 3].each { |x| return x * 10 if x == 2 }
  99
end
def test_lambda
  f = ->(x) { return x * 10 }
  f.call(2) + 5
end
[test_block, test_lambda]
') == [20, 25])
check("yield & block_given?", Ruby.eval('
def wrap(x)
  block_given? ? yield(x) : x
end
[wrap(5), wrap(5) { |n| n * 3 }]
') == [5, 15])

# --- 6. Classes, Modules, prepend/include/extend, Eigenclasses, super, method_missing, Struct, Data.define ---
check("class, inheritance, super, attr_accessor", Ruby.eval('
class Animal
  attr_accessor :name
  def initialize(name); @name = name; end
  def speak; "#{@name} makes a sound"; end
end
class Dog < Animal
  def speak; super + " (woof!)"; end
end
Dog.new("Rex").speak
') == "Rex makes a sound (woof!)")

check("module prepend overrides class method + super", Ruby.eval('
module Loud
  def greet; super.upcase + "!"; end
end
class Greeter
  prepend Loud
  def greet; "hello"; end
end
Greeter.new.greet
') == "HELLO!")

check("singleton class (class << self) and open class", Ruby.eval('
class Counter
  class << self
    def answer; 42; end
  end
end
class Integer
  def doubled; self * 2; end
end
[Counter.answer, 21.doubled]
') == [42, 42])

check("method_missing", Ruby.eval('
class Ghost
  def method_missing(name, *args)
    "#{name}:#{args.join(",")}"
  end
end
Ghost.new.fly(1, 2)
') == "fly:1,2")

check("Ruby 3.2-4.0 Data.define immutable value class + with", Ruby.eval('
Point = Data.define(:x, :y)
p1 = Point.new(x: 3, y: 4)
p2 = p1.with(y: 10)
[p1.x, p1.y, p2.x, p2.y, p1.frozen?, p1 == Point.new(3, 4)]
') == [3, 4, 3, 10, true, true])

check("Struct.new with block", Ruby.eval('
User = Struct.new(:first, :last) do
  def full; "#{first} #{last}"; end
end
User.new("Ada", "Lovelace").full
') == "Ada Lovelace")

# --- 7. Keyword args, shorthand hash, endless methods, multi-assign, safe nav ---
check("endless method + kwargs + shorthand hash", Ruby.eval('
def make_point(x:, y: 0, **extra) = {x:, y:, **extra}
h = make_point(x: 5, z: 9)
[h[:x], h[:y], h[:z]]
') == [5, 0, 9])

check_eval("multi-assign with splat", 'a, *mid, z = [1, 2, 3, 4, 5]; [a, mid, z]', [1, [2, 3, 4], 5])
check_eval("safe navigation &.", 'x = nil; [x&.upcase, "hi"&.upcase]', [nil, "HI"])

# --- 8. Ruby 3.0-4.0 Pattern Matching (case..in, array/hash/pin/guard/as, in, =>) ---
check("pattern matching array + guard + pin", Ruby.eval('
target = 10
res = case [10, 20, 30, 40]
in [^target, second, *rest] if second > 15
  [second, rest]
else
  :nope
end
res
') == [20, [30, 40]])

check("pattern matching hash + rightward =>", Ruby.eval('
{user: {name: "Erik", role: "admin"}} => {user: {name:, role:}}
"#{name}:#{role}"
') == "Erik:admin")

check_eval("one-line pattern test `in`", '[[1, 2] in [Integer, Integer], [1, "a"] in [Integer, Integer]]', [true, false])

# --- 9. Exceptions: begin/rescue/else/ensure/retry ---
check("rescue + retry + ensure", Ruby.eval('
attempts = 0
cleaned = false
val = begin
  attempts += 1
  raise ZeroDivisionError, "boom" if attempts < 3
  :ok
rescue ZeroDivisionError
  retry
ensure
  cleaned = true
end
[attempts, val, cleaned]
') == [3, "ok", true])

# --- 10. Collections, Enumerable, Enumerator, JSON, Math ---
check_eval("Enumerable pipeline", '(1..10).select(&:even?).map { it * 2 }.sum', 60)
check_eval("Array tally & group_by", 't = %w[a b a c a b].tally; [t["a"], t["b"], t["c"]]', [3, 2, 1])
check_eval("Enumerator next/peek/rewind", 'e = [10, 20].each; a = e.peek; b = e.next; c = e.next; e.rewind; [a, b, c, e.next]', [10, 10, 20, 10])
check_eval("JSON roundtrip", 'JSON.parse(JSON.generate({a: 1, b: [2, 3]}))["b"]', [2, 3])

# --- 11. Zero-copy Ruby <-> Tungsten calling protocol ---
vm = Ruby.vm
vm.register("hypot", ->(a) Math.sqrt(a[0].to_f * a[0].to_f + a[1].to_f * a[1].to_f))
sum_fn = ->(a)
  s = 0
  a[0].each ->(x) s += x
  s
vm.register("sum_all", sum_fn)
check_eval("Tungsten.hypot called directly from Ruby", 'Tungsten.hypot(3.0, 4.0)', ~5.0, vm)
check_eval("Tungsten.call(:sum_all, array) from Ruby", 'Tungsten.call(:sum_all, (1..100).to_a)', 5050, vm)

# --- 12. Cross-host regressions for the VM and binary data ---
check_eval("seed local in reused VM", 'seed = 41', 41, vm)
check_eval("read seeded local in new source", 'seed + 1', 42, vm)
check_eval("nested calls preserve caller locals", 'def inner; 99; end; def outer(x); inner; x; end; outer(7)', 7)
check_eval("register arguments preserve order", 'class A; def f(a,b,c); [a,b,c]; end; end; def run(o); a=1; o.f(a,a=2,a=3); end; run(A.new)', [1,2,3])
check_eval("cached send follows singleton and class", 'class A; def f(x); x+1; end; end; class B < A; def f(x); x*2; end; end; def test(x); x.f(3); end; a=A.new; b=B.new; first=[test(a),test(a),test(b)]; def b.f(x); x+7; end; [first,test(b),test(a)]', [[4,4,6],10,4])
check_eval("cached send follows private visibility", 'class A; def f; 1; end; end; def test(x); x.f; end; a=A.new; first=test(a); class A; def f; 2; end; end; second=test(a); class A; private :f; end; begin; test(a); rescue NoMethodError => e; [first,second,e.name.to_s]; end', [1,2,"f"])
check_eval("class and instance dispatch stay separate", 'class C; def self.f; 1; end; def f; 2; end; end; class D < C; end; def test(o); o.f; end; [test(D.new),test(D),test(D.new)]', [2,1,2])
check_eval("different selectors sharing a lookup slot", 'class A; def abcx; 1; end; def abcy; 2; end; end; a=A.new; [a.abcx,a.abcy,a.respond_to?(:abcz),a.abcx]', [1,2,false,1])
check_eval("nested mixin membership and lookup", 'module A; def value; 3; end; end; module B; prepend A; end; class C; end; class D < C; end; d=D.new; first=d.respond_to?(:value); class C; include B; end; [first,d.value,d.is_a?(A),d.is_a?(B),d.is_a?(C),d.is_a?(D),D.ancestors.take(4)==[D,C,A,B]]', [false,3,true,true,true,true,true])
check_eval("deferred caller scopes", 'class C; def f; caller_locations(1,2).map(&:label); end; def g; f; end; def h; g; end; end; C.new.h', ["C#g","C#h"])
check_eval("frozen write keeps the faulting frame", 'class C; def change(x); @x=x; end; def run(o); o.change(1); end; end; c=C.new; c.run(c); c.freeze; begin; c.run(c); rescue FrozenError=>e; [e.receiver==c,e.backtrace_locations.first(2).map(&:base_label)]; end', [true,["change","run"]])
check_eval("trace enabled after cache hit", 'class C; def f(n); n+1; end; def run(t); i=0; while i<3; t.enable if i==1; f(i); t.disable if i==1; i+=1; end; end; end; log=[]; t=TracePoint.new(:call){|e| log<<e.method_id.to_s if e.method_id==:f}; C.new.run(t); log', ["f"])
check_eval("block updates captured local", 'x = 1; [2, 3].each { |i| x += i }; x', 6)
check_eval("match data stays in its defining method", 'def f; /(b)/.match("b"); end; "a".match(/(a)/); f; $1', "a")
check_eval("recursive array union", 'a = [1]; 12.times { a << a }; (a | a).size', 2)
check_eval("recursive collection hash", 'a = []; h = {x: a}; a << h; {a => 9}.fetch([{x: a}])', 9)
check_eval("shared hash members", 'o = Object.new; def o.hash; $hits += 1; end; $hits = 0; a = [o]; [a, a].hash; $hits', 2)
check_eval("recursive Hash equality", 'a = {}; b = {}; a[:k] = a; b[:k] = b; a.eql?(b)', true)
# Only the instruction which raised chooses a handler. Handler, else and
# subsequent calls must see the outer exception and their own registers.
table_vm = Ruby.vm
check_eval("disjoint exception ranges catch direct and host raises", '
  def leaf(n)
    raise ArgumentError, "bad" if n == 0
    leaf(n - 1)
  end
  def ranges(x)
    s = 0
    begin
      leaf(4)
    rescue ArgumentError
      s += 3
    end
    begin
      s += x.fetch(0)
    rescue IndexError => e
      s += 5 if $! == e
    else
      s += 10
    end
    [s, $!]
  end
  [ranges([]), ranges([1])]
', [[8,nil],[14,nil]], table_vm)
ranges = table_vm.method_bytecode(table_vm.c_object.methods["ranges"])
indexed = ranges != nil && ranges.rescue_table != nil && ranges.rescues.size == 2
if indexed
  ranges.rescues.each ->(region)
    indexed = false if ranges.rescue_table[region.first] != region || ranges.rescue_table[region.stop] != nil
  pc = 0
  while pc < ranges.nops
    indexed = false if ranges.instructions[pc * 4] == RB_OP_PROTECT
    pc += 1
check("normal dispatch has no protected range entry opcode", indexed)
check_eval("retry and handler jumps resume at the right PC", '
  def again
    i = s = 0
    while i < 7
      begin
        i += 1
        1 / (i - 1)
        raise ArgumentError, "next" if i < 5
      rescue ZeroDivisionError
        retry
      rescue ArgumentError
        next
      end
      s += i
    end
    s
  end
  again
', 18, table_vm)
check_eval("a user operator can observe the rescued exception", '
  class Box
    def -(n)
      $!.message
    end
  end
  def subtract(x)
    begin
      leaf(2)
    rescue ArgumentError
      x -= 1
    end
    x
  end
  [subtract(2), subtract(Box.new)]
', [1,"bad"], table_vm)
check_eval("an exception in else or the handler reaches the outer caller", '
  def narrow(fail_body)
    begin
      leaf(1) if fail_body
    rescue ArgumentError
      raise TypeError, "handler"
    else
      raise ArgumentError, "else"
    end
  end
  def catch_outer(flag)
    narrow(flag)
  rescue => e
    [e.message, e.cause && e.cause.message, e.backtrace_locations.first.base_label]
  end
  [catch_outer(false), catch_outer(true), $!]
', [["else",nil,"narrow"],["handler","bad","narrow"],nil], table_vm)
check_eval("plain exception keeps message identity through copying and field writes", '
  def capture_message(s)
    raise ArgumentError, s
  rescue => e
    e
  end
  text = +"bad"
  e = capture_message(text)
  copy = e.dup
  e.instance_variable_set(:@extra, 5)
  [e.message.equal?(text), copy.message.equal?(text), copy.instance_variables, e.instance_variable_get(:@extra)]
', [true,true,[],5], table_vm)

# Observe the lazy state without asking the guest to render it first.
rescue_vm = Ruby.vm
captured = Ruby.eval_raw('
  def negative
    raise ArgumentError, "negative"
  end
  def save_error
    negative
  rescue ArgumentError => e
    e
  ensure
    1
  end
  save_error
', rescue_vm)
rescue_bc = rescue_vm.method_bytecode(rescue_vm.c_object.methods["save_error"])
check("method has a protected range and a cleanup", rescue_bc != nil && rescue_bc.rescues != nil &&
      rescue_bc.rescues.size == 1 && rescue_bc.rescues[0].cleanup != nil)
snapshot = captured.trace_data
check("a capture starts with one immutable snapshot", snapshot.is_a?(RbTraceSnapshot))
Ruby.eval('save_error', rescue_vm)
locations = captured.locations
check("location access leaves strings lazy after frame reuse", captured.trace_data.lines == snapshot &&
      locations[0].metadata.base_label == "negative" && locations[1].metadata.base_label == "save_error")
check("location text agrees with its snapshot", rescue_vm.trace.render(locations[0]).data == captured.backtrace[0].data)
captured = Ruby.eval_raw('save_error', rescue_vm)
check("string access leaves locations lazy", captured.backtrace.size >= 2 &&
      captured.trace_data.locations.is_a?(RbTraceSnapshot))
saved = Ruby.eval_raw('
  def collect_errors
    errors = []
    i = 0
    while i < 3
      begin
        negative
      rescue ArgumentError => e
        errors << e
      end
      i += 1
    end
    errors
  end
  list = collect_errors
  GC.start
  list
', rescue_vm)
check("a repeated raise shares its snapshot through collection", saved[0] != saved[1] &&
      saved[0].trace_data.is_a?(RbTraceSnapshot) && saved[0].trace_data == saved[1].trace_data &&
      saved[1].trace_data == saved[2].trace_data)
a_lines = saved[0].backtrace
b_lines = saved[1].backtrace
a_locs = saved[0].locations
b_locs = saved[1].locations
check("independent raises have separate mutable trace views", !rb_identical?(a_lines[0], b_lines[0]) &&
      !rb_identical?(a_locs[0], b_locs[0]) && rb_identical?(a_locs[0].metadata, b_locs[0].metadata) &&
      saved[2].trace_data.is_a?(RbTraceSnapshot))
check_eval("mutating a line or location does not alter cached metadata", '
  a,b,c = list
  a.backtrace.first << "edited"
  a.backtrace_locations.first.instance_variable_set(:@mark, 1)
  b.backtrace.pop
  [b.backtrace.first == c.backtrace.first, a.backtrace.first == c.backtrace.first,
   b.backtrace_locations.first.instance_variables, b.backtrace.size + 1 == c.backtrace.size]
', [true,false,[],true], rescue_vm)
check_eval("copies made before either view share the same arrays after replacement", '
  original = save_error
  copy = original.dup
  changed = original.exception("changed")
  copy.set_backtrace(["copy"])
  GC.start
  locs = copy.backtrace_locations
  [original.backtrace.equal?(changed.backtrace), locs.equal?(original.backtrace_locations),
   locs.equal?(changed.backtrace_locations), copy.backtrace, changed.message]
', [true,true,true,["copy"],"changed"], rescue_vm)
check_eval("replacing and reraising a copy preserves the first captured location", '
  original = save_error
  copy = original.dup
  copy.set_backtrace(nil)
  old_locations = copy.backtrace_locations
  begin
    raise copy
  rescue => other
    [other.equal?(copy), old_locations.equal?(original.backtrace_locations),
     other.backtrace_locations.equal?(old_locations), original.backtrace_locations.first.base_label]
  end
', [true,true,false,"negative"], rescue_vm)
check_eval("the same depth can represent distinct callers", '
  def first_reader
    negative
  rescue => e
    e
  end
  def next_reader
    negative
  rescue => e
    e
  end
  a = first_reader
  b = next_reader
  [a.backtrace_locations[1].base_label, b.backtrace_locations[1].base_label,
   a.backtrace[1] == b.backtrace[1]]
', ["first_reader","next_reader",false], rescue_vm)
check_eval("guarded reads honor singleton and class overrides after warmup", '
  def summary(e)
    [e.backtrace.first, e.backtrace_locations.first.base_label]
  end
  e = save_error
  summary(e)
  def e.backtrace
    ["new"]
  end
  loc = e.backtrace_locations.first
  def loc.base_label
    "changed"
  end
  a = summary(e)
  def e.backtrace_locations
    [self]
  end
  def e.base_label
    "error"
  end
  [a,summary(e)]
', [["new","changed"],["new","error"]], rescue_vm)
check_eval("an array iterator adds one lexical level and eval adds none", '
  def inner_label(x)
    caller_locations(1,1).first.label
  end
  def outer_label
    a = [1].map { |x| inner_label(x) }
    b = eval("caller_locations(0).first.label", binding)
    [a.first,b]
  end
  outer_label
', ["block in Object#outer_label","Object#outer_label"], rescue_vm)
check_eval("repeated backtrace frames have independent objects", '
  def recur(n, text)
    return text ? caller(1,5) : caller_locations(1,5) if n == 0
    recur(n-1, text)
  end
  lines = recur(6,true)
  frames = recur(6,false)
  lines[0] << "changed"
  [lines[0] == lines[1], lines[1] == frames[1].to_s, frames[0].equal?(frames[1])]
', [false,true,false])
check_eval("explicit strings preserve shared locations", 'a=save_error; b=a.dup; a.set_backtrace(["mine"]); [a.backtrace,b.backtrace_locations.equal?(a.backtrace_locations),a.backtrace_locations.first.base_label]', [["mine"],true,"negative"], rescue_vm)
check_eval("rescue retry restores state before ensure", '
  def retrying
    count = 0
    begin
      count += 1
      negative if count < 3
    rescue ArgumentError => previous
      retry
    ensure
      count += 10
    end
    [count, previous.message, $!]
  end
  retrying
', [13,"negative",nil], rescue_vm)
check_eval("nested rescue and bare reraise preserve cause", '
  def nested_errors
    begin
      negative
    rescue ArgumentError => first
      begin
        fail TypeError, "second"
      rescue TypeError => second
        linked = second.cause == first
      end
      raise
    end
  rescue ArgumentError => caught
    [linked, caught == first, caught == $!]
  end
  [nested_errors, $!]
', [[true,true,true],nil], rescue_vm)
check_eval("ensure supersedes return or exception", '
  def replace_exit(n)
    return 8 / n
  ensure
    return 42 if $!
  end
  [replace_exit(0), replace_exit(2), $!]
', [42,4,nil])
check_eval("exception factory ignores singleton new", 'class E < StandardError; def self.new(x); TypeError.new(x); end; end; [E.exception("m").class == E,E.new("m").class == TypeError]', [true,true])
check_eval("exception unwinds frames", 'begin; [1].each { raise "stop" }; rescue; 42; end', 42, vm)
check_eval("recursive exit restores caller", 'class A; def inner; raise "boom"; end; def middle; inner; end; def outer; middle; end; end; def probe; caller_locations(1,1).first.base_label; end; def after; probe; end; begin; A.new.outer; rescue => e; [e.backtrace_locations.first(3).map(&:label),after]; end', [["A#inner","A#middle","A#outer"],"after"], vm)
check_eval("nested register reuse", 'def local(n, set); x=n+3 if set; [n,x]; end; def scan(n); [local(n,true),local(n,false),local(n,true),n]; end; scan(4)', [[4,7],[4,nil],[4,7],4])
check_eval("return register and expression", 'def f(n); return if n<0; return n if n<2; x=n+1; return x if n==2; return f(n-1)+1; end; [f(-1),f(1),f(2),f(4)]', [nil,1,3,5])
check_eval("caller text agrees with locations", 'class C; def at(n); if n==0; [caller(1,3),caller_locations(1,3)]; else; at(n-1); end; end; end; lines,locs=C.new.at(5); [lines.size,lines==locs.map(&:to_s)]', [3,true])
check_eval("each yield resets locals", 'def adjust(x); x+5; end; [1,2,3,4].map{|x| y=adjust(x) if x%2==0; [x,y]}', [[1,nil],[2,7],[3,nil],[4,9]])
check_eval("nested iterator frames", 'def called(n); [n,n+1].map{|x|x*2}; end; [2,3].map{|x| called(x)}', [[4,6],[6,8]])
check_eval("throw through compiled block", 'def leave(x); throw :done,x if x==2; x; end; [catch(:done){ [1,2,3].map{|x|leave(x)} }, [4,5].map{|x|x+1}]', [2,[5,6]], vm)
check("frame balance", vm.stack_top == 0 && vm.call_depth == 0 && vm.trace.depth == 0)
check_eval("32-bit network order", '[0x12345678].pack("N").unpack("C*")', [18, 52, 86, 120])
check_eval("IEEE-754 bytes", '[1.25, -42.5].pack("gE").unpack("gE")', [~1.25, ~-42.5])
check_eval("zero and high bytes", '"\0\xff\200".unpack("C*")', [0, 255, 128])
check_eval("Base64 without line breaks", '["abc"].pack("m0").unpack1("m0")', "abc")

check_eval("validate complete UTF-8 scalars", '["\x80".valid_encoding?, "\u03bb".valid_encoding?]', [false, true])
check_eval("encoding declarations and Unicode escapes", '# encoding: binary
["\xff".encoding.name, "\u3042".encoding.name, __ENCODING__.name]', ["ASCII-8BIT", "UTF-8", "ASCII-8BIT"])
check_eval("subclass method overrides bytecode size", 'class S < String; def size; 42; end; end; def f(s); s.size; end; f(S.new("a"))', 42)
check_eval("transcode Unicode scalar", '"\u03bb".encode("UTF-16LE").bytes', [187, 3])

check_eval("negative zero", 'def neg(x); -x; end; [neg(0.0), -0.0].pack("g*").bytes', [128, 0, 0, 0, 128, 0, 0, 0])
check_eval("open-ended binary search", '(10..).bsearch { |x| x >= 10001 }', 10001)
check_eval("seeded binary output", 'Random.new(33).bytes(2).bytes', [20, 92])

check_eval("Math exponents", '[Math.frexp(0.5), Math.ldexp(0.5, 5)]', [[~0.5, 0], ~16.0])
check_eval("environment round trip", 'k="TUNGSTEN_RUBY_SPEC_ENV"; ENV[k]="abc"; [ENV[k].frozen?, ENV.delete(k)]', [true, "abc"])
check_eval("decimal halfway modes", '[5.55.round(1,half: :down), 5.55.round(1,half: :even), 150.round(-2)]', [~5.5, ~5.6, 200])
check_eval("rationalize", '0.3.rationalize(0.05).to_s', "1/3")
check_eval("large integer division", '[(10**342).fdiv(9*10**342), Integer.sqrt(10**40)]', [~0.1111111111111111, 100000000000000000000])
check_eval("instance update saves old value", 'def f; @n=3; @n += (@n=7); end; f', 10)
check_eval("wide immediate in update", 'def f; @n=1; @n+=18446744073709551618; @n.to_s; end; f', "18446744073709551619")
check_eval("buffer snapshots", 's=+"a"; s<<"b"; d=s.dup; h={s=>3}; s<<s; [s,d,h["ab"]]', ["abab","ab",3])
check_eval("byte counts between appends", 's=+""; s<<"\u00e9"; n=s.bytesize; e=s.empty?; s<<"\u6587"; [n,e,s.bytesize,s.length,s]', [2,false,5,2,"é文"])
check_eval("buffer overwrite", 's=+"a"; s<<0<<255; x=s.bytes; s.replace("x"); s.concat(s,s); [x,s]', [[97,0,195,191],"xxx"])
check_eval("singleton after hash read", 'def r(h); h[:x]; end; h={x:1}; a=r(h); def h.[](k); 9; end; [a,r(h)]', [1,9])
check_eval("hash literal snapshots earlier locals", 'def table(i); {i=>(i+=1), i=>i}; end; table(1).to_a', [[1,2],[2,2]])
check_eval("method global write and alias", '$value=2; alias $other $value; def record(i); x=($other=i); [x,$value]; end; record(8)', [8,8])
check_eval("method global trace hook", '$log=[]; trace_var(:$seen) { |x| $log << x }; def record(i); $seen=i; end; record(5); record(7); $log', [5,7])
check_eval("method match variables are local", 'def first(s); /(.+)/.match(s); $1; end; /(a)/.match("a"); [first("b"),$1]', ["b","a"])
check_eval("literal insertion bypasses overrides", 'class Hash; def []=(k,v); raise; end; end; def pairs(i); {0=>i,1=>i+1}; end; pairs(4).values', [4,5])
check_eval("class can publish a Kernel function", 'class Convert; public :Integer; end; Convert.new.Integer("15")', 15)
check_eval("reader cache respects replacement", 'class Box; attr_reader :v; end; def read(x); x.v; end; x=Box.new; a=read(x); def x.v; 8; end; [a,read(x)]', [nil,8])
check_eval("mixed builtin receivers", 'def read(x); [x[0],x.size,x.length]; end; [read([7]),read({0=>1,1=>2}),read("abc")]', [[7,1,1],[1,2,2],["a",3,3]])
check_eval("builtin site keyed by class", 'class Hash; def size; 17; end; def [](k); 99; end; end; def read(x); [x[0],x.size]; end; [read([7]),read({}),read([8])]', [[7,1],[99,17],[8,1]])
check_eval("array singleton after cache hit", 'def use(x); x[0]=3; [x[0],x.size]; end; a=[1]; b=use(a); def a.[](i); 10; end; def a.[]=(i,v); @x=v; end; def a.size; @x+1; end; [b,use(a),use([9])]', [[3,1],[10,4],[3,1]])
check_eval("frozen overridden writer", 'class A < Array; def []=(i,v); $v=v; end; end; def put(x); x[0]=42; end; [put([0]),put(A.new.freeze),$v]', [42,42,42])
check_eval("array offsets and growth", 'def swap(x); x[-1]=5; x[4]=6; [x[-6],x[5],x[-1],x]; end; swap([0,1])', [nil,nil,6,[0,5,nil,nil,6]])
check_eval("string literal append fallback", 'def add(x); x << "ab"; end; a=[]; s=add(+"x"); add(a); add(a); a[0]<<"1"; [s,a]', ["xab",["ab1","ab"]])
check_eval("string conversion fallback", 'def parse(s); s.to_i; end; s=+"-12"; v=parse(s); def s.to_i; 8; end; [v,parse(s),parse("0d12"),parse("42_9"),parse("18446744073709551617")]', [-12,8,12,429,18446744073709551617])
check_eval("wide signed hash keys", 'def remember(h,k,v); old=h[k]; h[k]=v; [old,h[k]]; end; h=Hash.new(-1); a=2**80+3; [remember(h,3,2),remember(h,a,4),remember(h,-a,6),remember(h,3,8),h.size]', [[-1,2],[-1,4],[-1,6],[2,8],3])
check_eval("literal append encoding", 'def add(s); s << "\u03bb"; end; s=add(+"abcd".b); [s.bytes,s.encoding.name]', [[97,98,99,100,206,187],"UTF-8"])
check_eval("literal incompatible encoding", 'def add(s); s << "\u03bb"; end; begin; add("\xff".b); rescue Encoding::CompatibilityError; true; end', true)
check_eval("array class override after hit", 'def read(a); a[0]; end; a=[9]; x=read(a); class Array; def [](i); 44; end; end; [x,read(a)]', [9,44])
check_eval("literal yield", 'e=Enumerator.new{|y| y<<"a"; y<<"b"}; [e.next,e.next]', ["a","b"])
check_eval("reopen Integer mid-frame", '
  def change
    Integer.class_eval { def +(n); self - n; end }
  end
  def compute(x)
    a=x+1
    change
    [a,x+1]
  end
  compute(3)
', [4,2])
check_eval("numeric override", 'class Integer; def +(n); self - n; end; end; def add(x); x + 2; end; [1+2,add(1)]', [-1, -1])
check_eval("multiply and add forms", 'def f(x,y,z); [x*y+z, z+x*y, x*3+7, x*y+2, x*3+z]; end; f(-3,5,2)', [-13,-13,-2,-13,-7])
check_eval("wide intermediate products", 'def f(x,y,z); [x*y+z, x*1000000000+1]; end; x=2**46; f(x,x,1-2**92)', [1,70368744177664000000001])
check_eval("word boundary arithmetic", 'def f(x,y); [x+1,y-1,x+x,y-x,x*2+1]; end; f(9223372036854775807,-9223372036854775808)', [9223372036854775808,-9223372036854775809,18446744073709551614,-18446744073709551615,18446744073709551615])
check_eval("promoting increments", 'def f(i,n); while i<n; i+=1; end; i; end; x=2**47; [f(x-1,x),f(x-2,x-1),f(x-1,x+2)]', [140737488355328,140737488355327,140737488355330])
check_eval("inclusive update and next", 'def f(n); i=0; while i<=n; if i==3; i+=2; next; end; i+=3; end; i; end; [f(-1),f(3),f(8)]', [0,5,11])
check_eval("comparison reads updated register", 'def f(i); begin; i+=2; end while i<i; i; end; f(1)', 3)
check_eval("multiply changes addition", 'class C; def *(n); Integer.class_eval { def +(n); self - n; end }; 15; end; end; def f(x); x*3+2; end; f(C.new)', 13)
check_eval("mixed multiply and add", 'def f(x,y,z); x*y+z; end; [f(2,3,0.5),f(0.5,3,2),f("ab",2,"!")]', [~6.5,~3.5,"abab!"])
check_eval("bitwise overrides after warmup", 'def f(x,y); [x&1,x|2,x^3,x&y,x|y,x^y]; end; a=f(5,3); class Integer; def &(n); 9; end; def |(n); 8; end; def ^(n); 7; end; end; [a,f(5,3)]', [[1,7,6,1,7,6],[9,8,7,9,8,7]])
check_eval("compound integer immediates", 'def f(x); x*=9; y=x; x%=7; [y,x]; end; f(-5)', [-45,4])
check_eval("compare after overridden addition", 'class C; def +(v); Integer.class_eval { def <(n); false; end }; 2; end; def <(n); true; end; end; def f(i); while i<4; i+=1; end; i; end; f(C.new)', 2)
check_eval("combined add and branch", 'def f(x,n); while x<n; x=x*2+1; end; x; end; [f(1,6),f(1,20)]', [7,31])
check_eval("resumable loop", 'class Gen; def each(n); i=0; while i<n; yield i*3+1; i+=1; end; end; end; e=Gen.new.to_enum(:each,3); [e.next,e.next,e.next]', [1,4,7])

check_eval("private builtin hash", 'class K; private :hash; end; k=K.new; {k=>123}.delete(k)', 123)
check_eval("symbol name cache", '[:foo.name.equal?("foo".to_sym.name), :"foo bar".inspect]', [true, ':"foo bar"'])
check_eval("symbol case mapping", "\[:Äbc.downcase.to_s, \"ß\".upcase, \"King\".downcase]", ["äbc", "SS", "king"])
check_eval("constant reflection", 'module M; X=1; private_constant :X; end; [M.const_get(:X), defined?(M::X)]', [1, nil])
check_eval("source line", 'def line; caller_locations(1,1).first.lineno; end; line', 1)

check_eval("mixin callbacks", 'm=Module.new { def self.included(c); c.const_set(:X,42); end }; Class.new { include m }.const_get(:X)', 42)
check_eval("class variable scope", 'class C; @@x=3; class << self; def x; @@x; end; end; end; C.x', 3)
check_eval("refinement scope", 'm=Module.new { refine Integer do; def f; self+3; end; end }; k=Class.new { using m; def g; 1.f; end }; [k.new.g,1.respond_to?(:f)]', [4,false])
check_eval("native array fields", 'a=[]; a.instance_variable_set(:@n,2); [a.dup.instance_variable_get(:@n), a.reject { false }.instance_variable_get(:@n)]', [2,nil])
check_eval("method proc forwards a block", 'def f; yield 7; end; method(:f).to_proc.call { |x| x*2 }', 14)
check_eval("symbol method body", 'k=Class.new { define_method(:f,&:+) }; k.new.f(3,4)', 7)
check_eval("alias retains body", 'class A; def x; 1; end; alias y x; def x; 2; end; end; [A.new.x,A.new.y]', [2,1])
check_eval("zlib checksums", 'require "zlib"; [Zlib.crc32("123456789"),Zlib.adler32("123456789")]', [3421780262,152961502])

check_eval("character set intersection", '"abca".delete("a-c","^b")', "b")
check_eval("regexp shorthand", '[/\s/.match?("\n"),/\w/.match?("\u00e9"),/\d/.match?("\u0662")]', [true,false,false])
check_eval("named captures", 'm=/(?<a>.)(.)(?<b>.)/.match("abc"); [m[:a],m[:b],m.size,m.offset(:b)]', ["a","c",3,[2,3]])
check_eval("replacement backreferences", '"abc".gsub(/(.)/, "<\\1>")', "<a><b><c>")
check_eval("snapshot before substitution", 's="abc"; s.sub!("a","z"); [$~.string,s]', ["abc","zbc"])
check_eval("regexp union", 'Regexp.union("a.", "bbb").match?("a.")', true)
check_eval("relative pathname", 'require "pathname"; Pathname.new("/x/y").relative_path_from("/x/z").to_s', "../y", vm)
check_eval("calendar reform", 'require "date"; Date.new(1582,10,4).succ.to_s', "1582-10-15", vm)
check_eval("ISO calendar", 'require "date"; Date.commercial(2004,1,1).to_s', "2003-12-29", vm)
check_eval("date parsing", 'require "date"; Date.strptime("04/06/00","%D").to_s', "2000-04-06", vm)
check_eval("time offsets", 'require "date"; DateTime.new(2001,2,3,4,5,6,"+03:00").new_offset.to_s', "2001-02-03T01:05:06+00:00", vm)

check_eval("split captured delimiter", '"a-b-c".split(/(-)/, 2)', ["a","-","b-c"])
check_eval("trim a single newline", '"abc\r\n\n".chomp', "abc\r\n")
check_eval("join path components", 'File.join("foo//","/bar",["baz"])', "foo/bar/baz")
check_eval("glob star", 'File.fnmatch("src/**/{a,b}.rb","src/sub/b.rb",File::FNM_PATHNAME|File::FNM_EXTGLOB)', true)
check_eval("exception cause", 'begin; begin; raise "inner"; rescue; raise "outer"; end; rescue => e; e.cause.message; end', "inner")
check_eval("synchronized queue", 'q=Queue.new([1,2]); q.close; [q.pop,q.pop,q.closed?]', [1,2,true])
check_eval("assignment as operand", '@n=0; [1 == @n += 1,@n]', [true,1])
check_eval("pipe buffer", 'IO.pipe { |r,w| w.write("abc"); w.close; c=r.getc; r.ungetc(c); [r.readpartial(2),r.read,r.eof?] }', ["ab","c",true])
check_eval("pipe lines", 'IO.pipe { |r,w| w.puts("one","two"); w.close; [r.gets(chomp:true), r.readlines, r.lineno] }', ["one",["two\n"],2])
check_eval("memory stream cursor", 'require "stringio"; io=StringIO.new(+"abcdef"); io.seek(1); [io.pread(2,3),io.getc,io.pos]', ["de","b",2])
check_eval("line enumerator options", 'require "stringio"; StringIO.new("a:b:").each_line(":",chomp:true).to_a', ["a","b"])
check_eval("inherited Enumerable alias", 'class Bag; include Enumerable; def each; yield 5; end; alias contents to_a; end; Bag.new.contents', [5])
check_eval("uppercase command", 'def LOG(msg); msg.upcase; end; LOG "test"', "TEST")
check_eval("class super", 'class Parent; def self.new; super; end; end; class Child < Parent; end; Child.new.class.name', "Child")
check_eval("implicit enumerator block", 'class Sequence; def each; return enum_for(:each) unless block_given?; yield 7; end; end; Sequence.new.each.next', 7)
check_eval("rational coercion", 'Rational(3,4).coerce(2).map { |n| [n.numerator,n.denominator] }', [[2,1],[3,4]])
check_eval("numeric equality inside containers", 'class Scalar; def ==(n); n == 1; end; end; [[1] == [Scalar.new], [1].eql?([Scalar.new])]', [true,false])
check("HalfSipHash empty message", rb_keyed_hash("", 0x03020100, 0x07060504) == 0x5b9f35a9)
check_eval("redirected print", 's=+""; def s.write(value); self << value.to_s; end; previous=$stdout; begin; $stdout=s; print :ok, 2; ensure; $stdout=previous; end; s', "ok2")
check_eval("eval shares outer local", 'a=123; 1.times {eval("a=456",binding)}; a', 456)
check_eval("binding copy", 'b=binding; b.eval("a=1"); c=b.dup; c.eval("a=2; z=3"); b.eval("q=4"); [b.eval("a"),b.local_variable_defined?(:z),c.local_variable_defined?(:q)]', [2,false,false])
check_eval("last participating capture", '/(a)(b)?(z)?/ =~ "ab"; $+', "b")
check_eval("binary regex offsets", '"\xE3\x83\x91\xE3\x83\xAD".b.gsub(/./n) { |c| c.getbyte(0).to_s + "/" }', "227/131/145/227/131/173/")
check_eval("throw tag identity", 'begin; catch(+"x") { throw(+"x", :wrong) }; rescue UncaughtThrowError; 7; end', 7)
check_eval("eval forwards arguments", 'def f(a,b:); [a,b,yield]; end; def g(...); eval("f(...)"); end; g(1,b:2){3}', [1,2,3])
check_eval("lexical block in define_method", 'klass=Class.new { define_method(:f) { |&b| [block_given?,b.call] } }; klass.new.f { 3 }', [false,3])
check_eval("signal name lookup", 'Signal.signame(Signal.list["IOT"])', "ABRT")
check_eval("class-bound super_method", 'class A; def f = 7; end; class B < A; def f = 8; end; B.new.method(:f).super_method.call', 7)
check_eval("curried block forwarding", '->(a,b,&blk){blk.call(a+b)}.curry.call(2).call(3){|v|v*2}', 10)
check_eval("proc copy hooks", 'class P < Proc; def initialize_copy(other); @copy=true; end; attr_reader :copy; end; p=P.new { 7 }; [p.dup.copy,p.copy,p.clone.call]', [true,nil,7])
check_eval("trace method alias", 'class T; def foo(x); x+1; end; alias bar foo; end; t=T.new; events=[]; trace=TracePoint.new(:call,:return){|e|events << [e.method_id.to_s,e.callee_id.to_s,e.event.to_s]}; trace.enable(target:t.method(:bar)){t.bar(1)}; events', [["foo","bar","call"],["foo","bar","return"]])
check_eval("trace exception and restore", 'a=[]; t=TracePoint.new(:raise,:rescue){|e|a << e.raised_exception.message}; begin; t.enable { begin; raise "oops"; rescue; raise "out"; end }; rescue; end; [a,t.enabled?]', [["oops","oops","out"],false])
check_eval("legacy trace events", 'a=[]; def traced_example; 1; end; set_trace_func(proc{|event,file,line,name,b,k|a << event if name == :traced_example}); traced_example; set_trace_func(nil); a', ["call","line","return"])
check_eval("comparable recursion", 'class C; include Comparable; def <=>(o); super; end; end; a=C.new; [a==a,a==C.new]', [true,false])
check_eval("alias on immediate", 'begin; 1.instance_eval { alias other to_s }; rescue TypeError; true; end', true)
check_eval("live binding registers", 'a=1; b=binding; b.eval("a=42"); [a,b.local_variable_get(:a)]', [42,42])
check_eval("private constant lookup", 'class A; X=1; private_constant :X; end; class B < A; def self.const_missing(name) = name.to_s; end; [B::X,defined?(B::X),B.const_get(:X)]', ["X",nil,1])
check_eval("qualified constant ancestors", 'module M; Q=5; end; include M; [Q,::Q,String::Q,defined?(String::Hash)]', [5,5,5,nil])
check_eval("private constant reopen", 'module M; class C; end; private_constant :C; end; begin; class M::C; end; rescue NameError => e; e.receiver == M; end', true)
check_eval("subclass registration", 'a=Class.new; b=Class.new(a); [a.subclasses,Class.new(b).superclass].then{|x,y| [x==[b],y==b]}', [true,true])
check_eval("block parameter destructuring", '[[1,[2,3]]].map{|(a,(b,c))| a+b+c}', [6])
check_eval("unassigned capture", '/(x)?/.match(""); [defined?($+),defined?($1)]', [nil,nil])
check_eval("copied splat assignment", 'a=[1,2]; *b=a; b<<3; a', [1,2])
check_eval("super with live arguments", 'class A; def f(*a,**k) = [a,k[:v]]; end; class B < A; def f(x=6,*a,v: 3); a<<8; x+=1; v*=2; [1].map{|x|super}.first; end; end; B.new.f', [[7,8],6])
check_eval("super suppress block", 'class A; def f = block_given?; end; class B < A; def f = super(&nil); end; B.new.f{}', false)
check_eval("mixed keyword keys", 'def f(a:,**kw); [a,kw["a"],kw[true]]; end; f("a"=>1,a:2,true=>3)', [2,1,3])
check_eval("keywords forbidden", 'def f(a,**nil); a; end; begin; f("a"=>1); rescue ArgumentError; true; end', true)
check_eval("case splat", 'a=[1,2]; case 2; when 3,*a; 4; end', 4)
check_eval("case deconstruction cache", 'o=Object.new; def o.deconstruct; @n=(@n||0)+1; [@n,@n]; end; case o; in [3]; false; in Object[n,^n]; n; end', 1)
check_eval("typed hash pattern", 'case {a:1,b:2}; in Hash(a: 0 | 1, **rest); rest[:b]; end', 2)
check_eval("duplicate pattern binding", 'begin; eval("case [1,2]; in [a,a]; end"); rescue SyntaxError; true; end', true)
check_eval("stable range literal", 'a=2.times.map{1..3}; a.first.equal?(a.last)', true)
check_eval("suffixed octal", '[042r.to_i,042i.imaginary]', [34,34])
check_eval("escaped return", 'def f; proc { begin; return :gone; rescue LocalJumpError => e; e.reason.to_s; end }; end; f.call', "return")
check_eval("index splat RHS", 'a=[]; a[0]=*[4]; a', [[4]])
check_eval("BasicObject has no hash", 'begin; {BasicObject.new => 1}; rescue NoMethodError => e; e.name.to_s; end', "hash")
check_eval("weak identity and equality", 'a=+"x"; b=+"x"; w=ObjectSpace::WeakMap.new; k=ObjectSpace::WeakKeyMap.new; w[a]=k[a]=1; [w[b],k[b],k.getkey(b).equal?(a),a.frozen?]', [nil,1,true,false])
check_eval("weak collection", 'm=ObjectSpace::WeakMap.new; k=Object.new; v=Object.new; m[k]=v; GC.start; found=m[k].equal?(v); v=nil; GC.start; [found,m.key?(k)]', [true,false])
check_eval("each object in closure", 'c=Class.new; f=->(o){proc{o}}.call(c.new); ObjectSpace.each_object(c).to_a.include?(f.call)', true)
check_eval("collection counters", 'n=GC.stat(:major_gc_count); GC.start; GC.stat[:major_gc_count] > n', true)
check_eval("guest heap counts after reuse, stress and compaction", 'GC.auto_compact = true
GC.start
GC.auto_compact = false
start = GC.stat(:heap_live_slots)
n = GC.stat(:total_allocated_objects)
f = GC.stat(:total_freed_objects)
GC.disable
a = Object.new
b = Object.new
GC.enable
b = nil
GC.start
GC.start
s = GC.stat
c = Object.new
first = [s[:heap_live_slots] - start, s[:heap_free_slots], s[:total_freed_objects] - f, GC.stat(:total_allocated_objects) - n, GC.stat(:heap_free_slots), a.equal?(c)]
GC.stress = true
3.times { Object.new }
GC.stress = false
GC.auto_compact = true
GC.start
[first, GC.stat(:heap_live_slots) - start, GC.stat(:heap_free_slots), GC.stat(:heap_available_slots) - start]', [[1,1,1,3,0,false],2,0,2])
check_eval("coverage snapshots", 'require "coverage"; Coverage.start(lines:true,eval:true); eval("1+2\n2+3",binding,"guest.rb"); a=Coverage.result(clear:true); [a["guest.rb"][:lines],Coverage.result["guest.rb"][:lines]]', [[1,1],[0,0]])
check_eval("inspect retry", 'defined?(retry)', "expression")
check_eval("output separator interpolation", '$\=":"; "a#{$\}b"', "a:b")
check_eval("bridge identity", 'Tungsten.__id__ == Tungsten.object_id', true)
check_eval("multiline return", 'def f; return 1,
  2; end; f', [1,2])
check_eval("group comment", '/a(?# escaped \) end)b/x.match("ab")[0]', "ab")
check_eval("binary negated class", '"\xCE\xB2".b.scan(/[^a-z]/).map(&:bytes)', [[206],[178]])
check_eval("comparable inside nested arrays", 'class C; include Comparable; def <=>(x); x==7 ? 0 : 1; end; end; [[C.new]] == [[7]]', true)
check_eval("uninitialized IO", 'begin; IO.allocate.read(1); rescue IOError => e; e.message; end', "uninitialized stream")
check_eval("NUL in array glob", 'begin; Dir.glob(["a", "b\x00c"]); rescue ArgumentError; true; end', true)
check_eval("system exit status", 's=SystemExit.new(12,"bye"); [s.status,s.success?,s.message]', [12,false,"bye"])
check_eval("class escapes", '/[\010\141]/.match?("\b") && /[\010\141]/.match?("a")', true)
if rb_native_posix?()
  check_eval("resume with independent frames", 'class C; def bounce; Fiber.yield(caller_locations(1,1).first.label); caller_locations(1,1).first.label; end; def outer; bounce; end; end; f=Fiber.new{ C.new.outer }; [f.resume,f.resume]', ["C#outer","C#outer"])
  check_eval("pipe descriptors", 'IO.pipe { |r,w| [r.fileno != w.fileno, r.sync, w.sync] }', [true,false,true])
  check_eval("pipe thread wakeup", 'IO.pipe { |r,w| t=Thread.new { w.write("x") }; result=r.read(1); t.join; result }', "x")
  check_eval("fiber handoff", 'f=Fiber.new { |x| y=Fiber.yield(x+2); y*3 }; [f.resume(5),f.resume(7)]', [7,21])
  check_eval("thread handoff", 'q=Queue.new; t=Thread.new { q << 21; 22 }; [q.pop,t.value]', [21,22])
  check_eval("earliest thread deadline", 't=Thread.new { sleep 1 }; sleep 0.01; alive=t.alive?; t.kill.join; alive', true)
  check_eval("masked exception", 'a=[]; begin; Thread.handle_interrupt(RuntimeError=>:never){ Thread.current.raise "later"; a << Thread.pending_interrupt? }; rescue => e; a << e.message; end; a', [true,"later"])

<< "Ruby 3.4/4.0 tests: " + PASS[0].to_s + " passed, " + FAIL[0].to_s + " failed"
exit(FAIL[0] > 0 ? 1 : 0)
