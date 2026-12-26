# An undefined name inside a string interpolation is the same error.
#
# spec: compiled-rejects -- did you mean 'total'?
# spec: interpreter-rejects -- did you mean 'total'?

total = 3
<< "sum: [totl]"
