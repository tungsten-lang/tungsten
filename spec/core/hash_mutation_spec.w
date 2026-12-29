# Hash mutation during iteration follows the Ruby-compatible contract on every
# host: overwriting and deleting are allowed, adding a new key is rejected.
# Iteration bookkeeping must unwind when either the guard or the user block
# raises, so the hash remains mutable after rescue.

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + " got " + got.to_s() + " want " + want.to_s()
    exit 1

# String and Symbol keys with the same spelling remain distinct table entries.
key_kinds = {}
key_kinds["same"] = 1
key_kinds[:same] = 2
check("hash.key_kind.string", key_kinds["same"], 1)
check("hash.key_kind.symbol", key_kinds[:same], 2)
check("hash.key_kind.size", key_kinds.size(), 2)
key_kinds.delete(:same)
check("hash.key_kind.deleted", key_kinds[:same], nil)
check("hash.key_kind.absent", key_kinds.has_key?(:same), false)
key_kinds.delete(:same)
check("hash.key_kind.other_live", key_kinds["same"], 1)

# Char and Codepoint immediates are stable keys.
char_keys = {}
char_keys[:-A] = 7
char_keys[U+00E9] = 9
check("hash.char.ascii", char_keys[:-A], 7)
check("hash.char.unicode", char_keys[U+00E9], 9)

# Overwriting a live key is not a structural mutation and remains allowed.
overwrite = {a: 1, b: 2}
overwrite.each -> (key, value)
  overwrite[key] = value + 10
check("hash.each.overwrite.a", overwrite[:a], 11)
check("hash.each.overwrite.b", overwrite[:b], 12)

# Deleting a not-yet-visited key is allowed and removes it from this traversal.
deleted = {a: 1, b: 2, c: 3}
seen = []
deleted.each -> (key, value)
  seen.push(key)
  if key == :a
    deleted.delete(:b)
check("hash.each.delete.seen", seen, [:a, :c])
check("hash.each.delete.size", deleted.size(), 2)

# Adding a key is rejected, and the iteration guard unwinds through rescue.
added = {a: 1, b: 2}
add_rejected = false
begin
  added.each -> (key, value)
    added[:new_key] = 3
rescue error
  add_rejected = error.to_s().include?("during iteration")
check("hash.each.add.rejected", add_rejected, true)
check("hash.each.add.unchanged", added.has_key?(:new_key), false)
added[:after_rescue] = 4
check("hash.each.add.guard_unwound", added[:after_rescue], 4)

# A user exception must unwind the same guard too.
raised = {a: 1}
begin
  raised.each -> (key, value)
    raise "user block failure"
rescue error
  nil
raised[:after_user_error] = 2
check("hash.each.user_error_unwound", raised[:after_user_error], 2)

# Non-local return from a block uses the same cleanup stack as exceptions.
-> leave_hash_each(hash)
  hash.each -> (key, value)
    return "left"
  "missed"

returned = {a: 1}
check("hash.each.nonlocal_return", leave_hash_each(returned), "left")
returned[:after_return] = 3
check("hash.each.nonlocal_return_unwound", returned[:after_return], 3)

# A rescued inner traversal must leave the outer guard in force. A deleted
# key is a fresh insertion even when its slot can be reused.
nested = {a: 1, b: 2, c: 3, d: 4, e: 5}
blocked = false
nested.each -> (key, value)
  if key == :a
    begin
      nested.each -> (k, v)
        nested[:e] = 9
        nested.delete(:c)
        raise "stop inner"
    rescue error
      nil
    begin
      nested[:c] = 6
    rescue error
      blocked = error.to_s().include?("during iteration")
check("hash.each.nested_guard", blocked, true)
check("hash.each.nested_overwrite", nested[:e], 9)
nested[:c] = 7
check("hash.each.reinsert_order", nested.keys(), [:a, :b, :d, :e, :c])

<< "hash mutation: all green"
