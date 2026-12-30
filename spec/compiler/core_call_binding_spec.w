# A program global must not turn a bare String method call in a
# reusable Core function into a call through the program variable.
replace = "application value"
raise "captured String replacement" if "one_two".dasherize() != "one-two"
raise "lost program binding" if replace != "application value"
<< "PASS Core call binding"
