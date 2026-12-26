# A name nothing defines is an error where it is read, and the message offers
# the closest name in scope. It used to be nil: this printed `3 velocty`.
#
# spec: compiled-rejects -- did you mean 'velocity'?
# spec: interpreter-rejects -- did you mean 'velocity'?

velocity = 5
mass = 3
<< mass * velocty
