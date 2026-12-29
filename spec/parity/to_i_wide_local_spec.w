# `to_i` of a value whose type the compiler does not know keeps every digit
# when the result is stored in a local variable. The compiled engine used to
# hold such a local as a 64-bit machine integer.
text = "15011085730595756687571"

-> returned(t)
  n = t.to_i
  n

-> plus(t)
  n = t.to_i
  n + 1

-> times(t)
  n = t.to_i
  n * 3

-> negated(t)
  n = t.to_i
  0 - n

-> compared(t)
  n = t.to_i
  "[n == 15011085730595756687571] [n > 5] [n < 5]"

-> argument(t, other)
  n = t.to_i
  other.gcd(n)

-> summed(list)
  total = 0
  i = 0
  while i < list.size
    total += list[i].to_i
    i += 1
  total

-> reassigned(t)
  n = 0
  n = t.to_i
  n

<< returned(text)
<< plus(text)
<< times(text)
<< negated(text)
<< compared(text)
<< argument(text, 3455113209013021894011877)
<< summed([text, "1", text])
<< reassigned(text)

["3455113209013021894011877 15011085730595756687571"].each -> (line)
  parts = line.split(" ")
  a = parts[0].to_i
  b = parts[1].to_i
  << a.gcd(b)
  << b.gcd(a)

# Smaller values, floats and machine integers answer as before.
<< returned("42")
<< plus("-7")
<< returned(~3.75)
<< returned(9007199254740993)
<< returned("140737488355328")
<< plus("9223372036854775806")
