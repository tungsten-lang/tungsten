# spec: compiled -- a million levels take the tree walker over a minute
#
# JSON.parse keeps open containers in an array, so nesting depth is bounded by
# memory. Regression: it called itself once per level, and a document this deep
# overflowed the native stack and killed the process with no error to rescue.
# json_rfc8259_spec.w covers a depth the interpreter can also reach.
#
# Run: `bin/tungsten spec/core/json_deep_nesting_spec.w`

-> check(name, ok)
  if ok
    << "PASS " + name
  else
    << "FAIL " + name
    exit 1

DEPTH = 1_000_000

value = JSON.parse("\[{\"a\":" * DEPTH + "null" + "}]" * DEPTH)
depth = 0
while value != nil
  value = value.is_a?(Hash) ? value["a"] : value[0]
  depth += 1
check("two million levels", depth == 2 * DEPTH)

message = ""
begin
  JSON.parse("\[" * DEPTH)
rescue e
  message = e.to_s
check("a million unterminated arrays", message == "JSON.parse: unexpected end of input at byte " + DEPTH.to_s)
