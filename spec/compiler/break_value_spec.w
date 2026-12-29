# spec: compiled-rejects -- break takes no value
# spec: interpreter-rejects -- break takes no value
# The call that `break` ends gives nil. The value was dropped without a word, with
# the condition after it.
<< [1, 2, 3].each -> (x)
  break x if x == 2
