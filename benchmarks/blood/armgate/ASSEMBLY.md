# Linked ARM64 instructions

[check.rb](check.rb) reads the final Mach-O files and symbol maps.
It checks that the division wrapper can branch to the fast path before
building its frame and that each arithmetic operator has direct callers.
The wide XOR helper uses paired vector loads and stores and extracts the
top lane without spilling Q registers.

In the [loop counts](loops.csv), eleven of twelve measured arms have zero
stack accesses in both releases. The read arm has two in each. The
[caller counts](callers.csv) cover the enclosing functions, including
their other branches. For the sparse switches, the check looks for the
six-bit extraction at shifts 4, 15 and 25 and requires 32-byte alignment.

The literal-fill check compares both IR files. Clang can inline the
single-byte fill with a reserve check and fall back to
`w_strbuf_try_fill`. Cinder selects its own fill loop. The resident
executable also has to contain paired stores in the measured function.

Run `ruby check.rb RELEASE_DIR RESIDENT_EXECUTABLE` with the measured
release and its maps, including the append IR and the three flow builds.
The CSVs identify the measurements. Compiled binaries are local outputs.
