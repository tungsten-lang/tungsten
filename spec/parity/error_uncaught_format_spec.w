## parity xfail the interpreter lays an uncaught error out like a compile error ("error: " and blank lines), a compiled program without them; message, place and excerpt are the same (scripts/test-uncaught-errors.sh)
# Errors: an uncaught raise at top level — message shape, locator, exit code.
#
# Cross-engine parity spec (scripts/parity.sh).

<< "before"
raise "unhandled boom"
<< "after"
