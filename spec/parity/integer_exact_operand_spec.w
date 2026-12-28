# Integers: an exact operand keeps the whole expression exact. `## int` and
# `## big` locals, `**`, `n!` and `n#` are exact, and so is arithmetic on them.
#
# Cross-engine parity spec (scripts/parity.sh). The interpreter looked only at
# an operator's direct operands, so `(g - 1) * 2` with an exact g gave -4 and
# `20! * 21` was not `21!`.

g = 9223372036854775807 ## int
h = 9223372036854775807 ## big
<< "sub.sub [0 - g - 2]"
<< "add.add [g - 1 + 2]"
<< "neg.sub [-g - 2]"
<< "group.mul [(g - 1) * 2]"
<< "nested.mul [2 * (1 + (g - 1))]"
<< "div.add [g / 1 + 1]"
<< "mod.add [g % 9223372036854775807 + g + 1]"
<< "big.sub.sub [0 - h - 2]"
<< "ascribed [(9223372036854775806 ## int) - 1 + 3]"
p = 2 ** 62 - 1 + 2 ** 62 + 1
<< "pow [p]"
f = 20! * 21
<< "factorial [f == 21!] [f]"
q = 47# * 53
<< "primorial [q == 53#] [q]"
