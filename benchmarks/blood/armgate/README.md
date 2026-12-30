# ARM64 caller and cache checks

This run compares the [armkeep release](../armkeep/README.md) with the
next Apple M3 Max builds. The [binary hashes](binaries.csv) identify the
executables used for the measurements. Later integrations can change
their layout and their timings.

Of 146 cases, Cinder beat Clang in 60, tied in one and took longer in 85.
The [linked code comparison](GAPS.md) found identical instructions in
the selected function for 51 of those 85 slower cases. A timing difference
can also come from callers, allocation, layout and the measurement loop.
Some tests take less than one timer tick per operation.

- [Paired medians and repeat runs](MEASUREMENTS.md) come from the CSVs in
  this directory. Run `ruby summary.rb` here to recompute the tables.
- [Targeted repeats](targets.csv) cover two XOR widths and a one-word
  remainder. [targets.rb](targets.rb) rotates the launch order.
- [Linked instructions](ASSEMBLY.md) describes the checks on the measured
  release. [callers.csv](callers.csv) and [loops.csv](loops.csv) contain
  the instruction counts.
