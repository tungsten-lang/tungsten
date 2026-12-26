# Functions whose compiled bodies differ in one operand must stay separate.
# The compiler merges functions with equal content hashes, and a field missing
# from the hash used to merge these: `f` and `g` both ran `add_one`, and every
# two-argument wrapper ran `plus`.
-> check(name, got, want)
  if got != want
    << "FAIL [name]: got [got], want [want]"
    exit(1)
  << "PASS [name]"

fn add_one(x)
  x + 1

fn times_hundred(x)
  x * 100

fn plus(x, y)
  x + y

fn times(x, y)
  x * y

fn eleven
  11

fn twenty_two
  22

-> f(x)
  add_one(x)

-> g(x)
  times_hundred(x)

-> h(x)
  times_hundred(x)

-> sum(x, y)
  plus(x, y)

-> product(x, y)
  times(x, y)

-> twice_first(x, y)
  plus(x, x)

-> twice_second(x, y)
  plus(y, y)

-> low
  eleven

-> high
  twenty_two

+ Lab
  -> kelvin(t)
    add_one(t)

  -> scaled(t)
    times_hundred(t)

check("memoized callee, first", f(5), 6)
check("memoized callee, second", g(5), 500)
check("identical wrappers agree", h(5), 500)
check("two arguments, plus", sum(3, 4), 7)
check("two arguments, times", product(3, 4), 12)
check("same callee, first argument", twice_first(3, 4), 6)
check("same callee, second argument", twice_second(3, 4), 8)
check("no arguments, first", low, 11)
check("no arguments, second", high, 22)
check("methods, first", Lab.new.kelvin(5), 6)
check("methods, second", Lab.new.scaled(5), 500)
