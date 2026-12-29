# A single dot operator takes the runtime kernel even when a larger tree
# would fuse. Exercise scalar broadcasting without a second operator.
-> check(got, want)
  raise "got [got], expected [want]" if got != want

x = f64[2]
x[0] = ~1.25
x[1] = ~2.5
factor = ~2.0
y = x .* factor
check(y.size(), 2)
check(y[0], ~2.5)
check(y[1], ~5.0)
check(x[1], ~2.5)
check((x .- 1)[0], ~0.25)
check((x ./ factor)[1], ~1.25)
tail = x.slice_view(1, 1)
check((tail .* factor)[0], ~5.0)

boxed = [~1.25, 10]
check((boxed .+ ~0.5)[0], ~1.75)
check((boxed .* 3)[1], 30)

words = i64[2]
words[0] = 5
words[1] = 12
check((words .+ 10)[1], 22)
check((words .| 2)[0], 7)
check((words .& 6)[1], 4)
check((words .^ 3)[0], 6)
check((words .<< 2)[0], 20)
check((words .>> 2)[1], 3)
check((words ./ 0)[0], 0)

empty = f32[0]
check((empty .* factor).size(), 0)

# Only an actual scalar broadcasts. A one-element array still has to match.
check((x .+ y)[1], ~7.5)
short = f64[1]
caught = false
begin
  wrong = x .+ short
rescue e
  caught = true
check(caught, true)
<< "PASS elementwise scalar broadcast"
