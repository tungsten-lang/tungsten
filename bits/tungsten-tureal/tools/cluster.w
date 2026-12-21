use ../lib/cluster_import
GC.enable
args = argv()
raise "Usage: cluster source.gltf output.tmg (optional mesh and primitive indices)" if args.size < 2 || args.size > 4
mesh = args.size > 2 ? args[2].to_i : 0
primitive = args.size > 3 ? args[3].to_i : 0
cook = Tureal:ClusterImport.new(args[0]).load(mesh,primitive)
cook.write(args[1])
<< "Source triangles   [cook.triangles]   Clusters   [cook.count]   Root triangles   [cook.root_triangles]"
