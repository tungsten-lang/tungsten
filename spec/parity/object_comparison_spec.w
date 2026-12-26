# Objects in comparisons: `!=` is false exactly when the class's own `==`
# returns true, a literal on the right still reaches that `==`, and an object on
# the right of `<`, `<=`, `>` or `>=` answers through its `<=>`. Compiled, a `==`
# that returned nil or a string gave a meaningless value for `!=`, and `1 < x`
# was false for every object x. The interpreter compared `x == 1` without
# calling the class's `==`.
#
# Cross-engine parity spec (scripts/parity.sh).

+ Answers
  -> new(@answer)
  -> ==(other)
    @answer

+ Meters
  -> new(@n)
  ro :n
  -> <=>(other)
    m = type(other) == "Meters" ? other.n : other
    @n <=> m

answers = [nil, false, true, 7, "same"]
i = 0
while i < answers.size
  x = Answers.new(answers[i])
  << "answer [i]: ==[x == 1] !=[x != 1] variable ==[x == i] !=[x != i]"
  i += 1

things = [1, Meters.new(3), 5, ~2.5]
one = things[0]
m = things[1]
five = things[2]
half = things[3]
<< "1<m [one < m] 1<=m [one <= m] 1>m [one > m] 1>=m [one >= m]"
<< "5<m [five < m] 5>m [five > m] ~2.5<m [half < m]"
<< "m<1 [m < one] m>1 [m > one] m<5 [m < five]"
<< "equal: 3<=m [3 <= m] 3>=m [3 >= m] 3<m [3 < m]"

same = Meters.new(3)
<< "hash: itself [m.hash == m.hash] an equal object [m.hash == same.hash]"
blank = BlankSlate.new
<< "hash of a blank slate [blank.hash == blank.hash]"
<< "ancestry: [blank.is_a?(Object)] [blank.is_a?(BlankSlate)]"
