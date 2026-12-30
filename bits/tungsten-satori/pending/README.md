# Pending modular proofs

These 17 modules and their matching axiom checks depend on
`analysis.cm_banaszczyk_short_basis`. Its source is absent from the prelude.
The direct import is in
[`short_lattice_class_labels.sat`](prelude/modular/short_lattice_class_labels.sat).
The other 16 modules import it transitively.

The directory mirrors the Satori source tree. Once the dependency is available,
restore the modules to `prelude/modular/` and their checks to `spec/` together.
Run `bin/satori check` on the restored checks before counting these results as
verified.
