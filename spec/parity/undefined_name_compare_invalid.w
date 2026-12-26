# Comparing with nil does not make an undefined name defined.
#
# spec: compiled-rejects -- Undefined variable or method 'totl'
# spec: interpreter-rejects -- Undefined variable or method 'totl'

total = 0
if totl == nil
  << "nothing yet"
<< total
