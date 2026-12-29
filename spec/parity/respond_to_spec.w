# respond_to? said no for every text, number and collection in compiled code, and
# yes for any builtin name on any value in the interpreter, which also passed over
# an overriding method with a block parameter when no block was given.
<< ["a".respond_to?(:size), "a".respond_to?("upcase"), [1].respond_to?(:map), [1].respond_to?(:push), {a: 1}.respond_to?(:keys)].to_s
<< [5.respond_to?(:abs), ~1.5.respond_to?(:floor), 5.respond_to?(:keys), "a".respond_to?(:nope), [1].respond_to?(:nope)].to_s

+ A
  ro :n
  -> new(@n)
  -> greet
    "a"
  -> .make
    1

+ B < A
  -> greet(&b)
    "b" + super()

b = B.new(1)
<< [b.respond_to?(:greet), b.respond_to?(:n), b.respond_to?(:to_s), b.respond_to?(:nope)].to_s
<< [b.respond_to?(:class), b.respond_to?(:class_name), 5.respond_to?(:class_name), B.respond_to?(:class)].to_s
<< [B.respond_to?(:make), B.respond_to?(:greet), A.respond_to?(:make)].to_s
<< b.greet
<< [b.is_a?(Object), 5.is_a?(Object), nil.is_a?(Object), b.is_a?(A), A.new(1).is_a?(B)].to_s
