# "Did you mean" for misspelled names, for lowering and the interpreter.
# core/runtime/near_match.w describes when two names are close. The runtime uses
# the same code for the undefined methods of compiled programs.

# The name in the Array `candidates` nearest to `name`, or nil when none is close.
# The hosts that build stage 1 have no such function: they make no suggestions.
-> near_match(name, candidates)
  if runtime_identity() != "compiled-runtime"
    return nil
  ccall_rawargs("w_near_match", name, candidates)

# The end of an "undefined ..." message: empty when no candidate is close.
-> did_you_mean(name, candidates)
  near = near_match(name, candidates)
  if near == nil
    return ""
  " — did you mean '" + near.to_s() + "'?"

# `hint` explains a name from another language, or is nil.
-> undefined_class_message(name, hint, candidates)
  if hint != nil
    return "Undefined class '" + name + "' — " + hint
  "Undefined class '" + name + "'" + did_you_mean(name, candidates)

# Core classes a program can name without loading them (`auto` lines in
# core/tungsten.w), noted by the loader for the messages above.
autoload_class_names = {registry: nil}

# The names in `known` and the core classes.
-> class_name_candidates(known)
  names = []
  known.keys().each -> (name)
    names.push(name) if !name.include?("$")
  registry = autoload_class_names[:registry]
  if registry != nil
    registry.keys().each -> (name)
      names.push("" + name.to_s())
  names

# What a bare call to the unknown `name` can mean: a class for `Name(...)`,
# otherwise a function.
-> called_name_candidates(name, functions, classes)
  first = name.slice(0, 1)
  first >= "A" && first <= "Z" ? class_name_candidates(classes) : functions.keys()
