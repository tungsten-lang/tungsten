# An undefined class name used to be nil, so this failed as a call on nil.
#
# spec: compiled-rejects -- Undefined class 'Tnak'
# spec: interpreter-rejects -- Undefined class 'Tnak'

+ Tank
  -> level
    4

<< Tnak.new.level
