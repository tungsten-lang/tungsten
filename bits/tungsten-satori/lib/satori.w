# Satori — full library entry point (checker + discovery suite).
#
# Use `lib/checker` when only proof checking, tactics, lookup and caching are
# needed. This entry point adds the discovery modules under `lib/discovery/`
# for `satori-discover`, specs and benchmarks.

use checker
use discovery/invention
use discovery/conservation
use discovery/coordinates
use discovery/primitive_search
use discovery/extension_witness
use discovery/norm_witness
use discovery/symmetry
use discovery/auxiliary
use discovery/discovery_bridges
use discovery/separated_product
use discovery/discovery_frontier
use discovery/exchange_discovery
use discovery/structure_discovery
use discovery/invariant_discovery
use discovery/algebra_discovery
use discovery/root_discovery
use discovery/cubic_discovery
use discovery/construction_discovery
use discovery/tensor_discovery
use discovery/sl2_conic
use discovery/representation_basis
use discovery/vector_discovery
use discovery/mixed_minimum
use discovery/auxiliary_lift
use discovery/simple_ideal
use discovery/ambient_extension
use discovery/input_minimum
use discovery/metric_gap
use discovery/sl2_transport
use discovery/natural_bracket
use discovery/unitary_certificate
use discovery/operator_paths
use discovery/fundamental_module
use discovery/highest_certificate
use discovery/weyl_character
use discovery/highest_tensor
use discovery/casimir
use discovery/weyl_realization
use discovery/decomposition_certificate
use discovery/exceptional_discovery
use discovery/split_obstruction
use discovery/discovery

-> satori_main(args)
  if args.size > 0
    if args[0] == "prove"
      return satori_prove(satori_root, args)
    if args[0] == "discover-highest"
      return satori_discover_highest(args)
    if args[0] == "discover-exchange"
      return satori_discover_exchange(satori_root, args)
    if args[0] == "discover-structure"
      return satori_discover_structure(satori_root, args)
    if ["discover-invariant", "discover-algebra", "discover-roots", "discover-jordan", "discover-cubic", "discover-exceptional", "discover-extension"].include?(args[0])
      return satori_discover_invariant(satori_root, args)
  satori_checker_main(args)
