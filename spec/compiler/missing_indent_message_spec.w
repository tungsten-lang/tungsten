# spec: compiled-rejects -- Expected an indented block after `if`, got `<<`
# spec: interpreter-rejects -- Expected an indented block after `if`, got `<<`
#
# The body of an `if` is not indented. The message named the token by number:
# "Expected 9, got PUTS_OP(<<)".

x = 5
if x > 3
<< "big"
