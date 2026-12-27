# An integer divided by zero raises ZeroDivisionError, which a program can
# rescue, for every spelling and operand type: `/` and `%`, literals and
# variables, untyped and machine integers, BigInt, compound assignment and
# divmod. A Float divided by zero stays infinite. INT64_MIN / -1 wraps like the
# other machine integer operators. Compiled code used to leave the first to
# LLVM, where it is undefined: `10 / 0` printed 0.
#
# Cross-engine parity spec (scripts/parity.sh).

-> tri(name)
  begin
    r = yield
    << "[name] = [r]"
  rescue e: ZeroDivisionError
    << "[name] raised [e.class] [e.message]"

-> gen(a, b)
  a / b
-> gen_mod(a, b)
  a % b
-> typed(a, b) (i64 i64) i64
  a / b
-> typed_mod(a, b) (i64 i64) i64
  a % b
-> typedu(a, b) (u64 u64) u64
  a / b
-> typedu_mod(a, b) (u64 u64) u64
  a % b
-> compound(n)
  x = 10
  x /= n
  x
-> compound_mod(n)
  x = 10
  x %= n
  x
-> least_over(n) (i64) i64
  least = -9223372036854775807 - 1 ## i64
  least / n
-> least_mod(n) (i64) i64
  least = -9223372036854775807 - 1 ## i64
  least % n
-> wide(n) (i64) i64
  a = 10 ## i128
  b = n ## i128
  c = a / b ## i128
  c ## i64
-> compound64(n) (i64) i64
  x = 10 ## i64
  x /= n
  x
tri("literal") -> 10 / 0
tri("literal mod") -> 10 % 0
n = 0
tri("var") -> 10 / n
tri("gen") -> gen(10, 0)
tri("gen ok") -> gen(10, 5)
tri("gen_mod") -> gen_mod(10, 0)
tri("typed") -> typed(10, 0)
tri("typed ok") -> typed(10, 3)
tri("typed neg") -> typed(10, -1)
tri("typed_mod neg") -> typed_mod(10, -1)
tri("typed_mod") -> typed_mod(10, 0)
tri("typedu") -> typedu(10, 0)
tri("typedu_mod") -> typedu_mod(10, 0)
tri("typedu ok") -> typedu(10, 3)
tri("compound") -> compound(0)
tri("compound_mod") -> compound_mod(0)
tri("compound64") -> compound64(0)
tri("compound64 ok") -> compound64(5)
big = 2 ** 100
tri("big") -> big / 0
tri("bigmod") -> big % 0
tri("float") -> ~1.0 / 0 > 1000
xs = [4, 0]
tri("index op") -> xs[0] /= xs[1]
ys = i64[2]
ys[0] = 9
tri("typed array op") -> ys[0] /= ys[1]
tri("divmod") -> 10.divmod(0)
$g = 5
tri("gvar") -> $g /= n
tri("least / -1") -> least_over(-1)
tri("least % -1") -> least_mod(-1)
tri("least / 0") -> least_over(0)
tri("wide") -> wide(0)
tri("wide ok") -> wide(-1)
# The named divisions, on a small and on a big integer.
tri("tdiv") -> 7.tdiv(n)
tri("tmod") -> 7.tmod(n)
tri("tdivmod") -> 7.tdivmod(n)
tri("fdiv") -> 7.fdiv(n)
tri("fmod") -> 7.fmod(n)
tri("fdivmod") -> 7.fdivmod(n)
tri("cdiv") -> 7.cdiv(n)
tri("cmod") -> 7.cmod(n)
tri("cdivmod") -> 7.cdivmod(n)
tri("divexact") -> 7.divexact(n)
tri("cdiv ok") -> 7.cdiv(2)
tri("big tdiv") -> big.tdiv(n)
tri("big tmod") -> big.tmod(n)
tri("big fdiv") -> big.fdiv(n)
tri("big cdiv") -> big.cdiv(n)
tri("big divexact") -> big.divexact(n)
<< "after"
