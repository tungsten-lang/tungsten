# spec: compiled-rejects -- Undefined class 'Nope'
# spec: interpreter-rejects -- Undefined class 'Nope'
# A compiled program with a superclass that nothing defines did not start, and the
# interpreter took the class for one without a superclass.
+ X < Nope
  -> a
    1
<< X.new().a
