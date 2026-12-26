# A method or class that does not exist: the message names the receiver's type
# and suggests a near name (core/runtime/near_match.w), the same on every engine.
#
# Compiled, an undefined class was nil, so `Kennell.new` failed with "undefined
# method 'new' for Nil"; the interpreter printed the receiver's value.
#
# Cross-engine parity spec (scripts/parity.sh).

+ Kennel
  -> bark
    "woof"
  -> speak
    self.brak
  -> speak_bare
    brak(1)
  -> .open
    "open"

+ Shelter < Kennel
  -> feed
    "yum"

begin
  Kennel.new.brak
rescue e: NoMethodError
  << "method: [e.message]"
begin
  Shelter.new.brak
rescue e: NoMethodError
  << "inherited: [e.message]"
begin
  Kennel.new.speak
rescue e: NoMethodError
  << "through self: [e.message]"
begin
  Kennel.new.speak_bare
rescue e: NoMethodError
  << "bare call: [e.message]"
begin
  Kennel.opne
rescue e: NoMethodError
  << "class method: [e.message]"
begin
  Kennel.new.quarantine
rescue e: NoMethodError
  << "nothing near: [e.message]"
begin
  [1, 2].frist
rescue e: NoMethodError
  << "array: [e.message]"
begin
  "abc".upcse
rescue e: NoMethodError
  << "string: [e.message]"
begin
  {a: 1}.kesy
rescue e: NoMethodError
  << "hash: [e.message]"
begin
  12.flor
rescue e: NoMethodError
  << "int: [e.message]"
begin
  nil.anything
rescue e: NoMethodError
  << "nil: [e.message]"

begin
  Kennell.new
rescue e
  << "class: [e.to_s]"
begin
  Aray.new
rescue e
  << "core class: [e.to_s]"
begin
  Qwertyuiop.new
rescue e
  << "no near class: [e.to_s]"
begin
  << Kennell
rescue e
  << "class as a value: [e.to_s]"

# Only running the expression raises.
if 1 > 2
  Nowhere.new
<< "not reached"
