# spec: compiled-rejects -- break outside of a loop or block
# spec: interpreter-rejects -- break outside of a loop or block
# `break` and `next` need a loop or a block around them, in the same method.
# Compiled code ignored them, and the interpreter ended the program with an error
# that nothing could rescue.
-> first(xs)
  break if xs.empty?
  xs[0]
<< first([1])
<< first([])
