# Strict `+`: "5" + 3 and 5 + "3" raise a TypeError instead of coercing. This
# program never names the class, and the rescued value is an instance of it.

hit = false
begin
  x = "5" + 3
  << x
rescue e
  hit = true
  if "[e.class]: [e.message]" != "TypeError: no implicit conversion of Int into String"
    << "FAIL: string + int wrong error: [e.class]: [e.message]"
    exit 1
if hit == false
  << "FAIL: string + int did not raise"
  exit 1

hit = false
begin
  x = 5 + "3"
  << x
rescue e
  hit = true
  if "[e.class]: [e.message]" != "TypeError: String can't be coerced into Int"
    << "FAIL: int + string wrong error: [e.class]: [e.message]"
    exit 1
if hit == false
  << "FAIL: int + string did not raise"
  exit 1

# `+=` is the same operator.
hit = false
label = "5"
begin
  label += 3
rescue e
  hit = true
  if "[e.class]: [e.message]" != "TypeError: no implicit conversion of Int into String"
    << "FAIL: string += int wrong error: [e.class]: [e.message]"
    exit 1
if hit == false
  << "FAIL: string += int did not raise"
  exit 1

# Text-with-text still concatenates; interpolation is untouched.
if "a" + "b" != "ab"
  << "FAIL: string + string broke"
  exit 1
if "ab" + 'c' != "abc"
  << "FAIL: string + char broke"
  exit 1
n = 42
if "n is [n]!" != "n is 42!"
  << "FAIL: interpolation broke"
  exit 1

<< "plus_type_error interpreter: all checks passed"
