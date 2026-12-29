# Messages live on declarations, never on interned ClassRef or Var leaves.
# A warning set belongs to one compilation or interpreter, including its
# dependencies. The next file in a compile-batch starts with a fresh set.
-> deprecation_warning(definition, owner = nil)
  message = ast_get(definition, :deprecation)
  return nil if message == nil
  name = ast_get(definition, :public_name)
  name = definition.name if name == nil
  if owner != nil
    separator = definition.is_class_method == true ? "." : "#"
    name = owner + separator + name
  # Keep cold, cached and interpreted diagnostics on a single line.
  "warning: " + name + " is deprecated. " + message.replace("\n", " ").replace("\r", " ")

-> warn_deprecated_once(warnings, warning)
  if warning != nil && warnings[warning] != true
    warnings[warning] = true
    ccall("w_eputs", warning)
  nil
