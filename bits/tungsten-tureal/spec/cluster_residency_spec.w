use ../lib/cluster_storage
use ../lib/cluster_residency

+ PageShapes
  ro :count
  -> new
    # Four small pages, two large, one root. All sizes are in vertices.
    @sizes = [0,10,10,10,11,65,89,100]
    @count = 7

  -> bytes(id)
    36*@sizes[id]-6

tree = PageShapes.new
storage = Tureal:ClusterStorage.new(tree,3,0)
raise "Shared stride" if storage.stride != 36*11 || storage.dedicated != 2
raise "Unexpected budget" if storage.bytes != 36*(100+65+89+22)
raise "Ceiling" if Tureal:ClusterStorage.new(tree,7,storage.bytes).capacity != 3
raise "Tight ceiling" if Tureal:ClusterStorage.new(tree,7,storage.bytes-1).capacity != 1
all = Tureal:ClusterStorage.new(tree,7,0)
raise "Fully resident" if all.dedicated != 6 || all.bytes != 36*(100+65+89+41)
[7,5,6].each_with_index ->(id,i) storage.commit(id,i)
fixed = storage.destination(5,1)
a = storage.destination(1,1)
storage.commit(1,1)
b = storage.destination(2,2)
storage.commit(2,2)
raise "Aliased blocks" if a == b || a == fixed || b == fixed
raise "Unstable backing" if storage.destination(5,2) != fixed
storage.commit(5,2)
raise "Free list" if storage.destination(4,2) != b
<< "PASS optimized aligned storage, exact ceilings, retained offsets and pool reuse"

# A full root split with one child awaiting its second descendant.
# The seven-node tree has leaves 1..4, parents 5 and 6 and root 7.
links = i32[16]
info = i64[16]
status = u8[8]
slots = i32[8]
occupants = i32[7]
used = i64[7]
stack = i32[7]
mask = u8[7]
totals = i64[2]
3.times ->(i)
  links[10+2*i] = 2*i+1
  links[11+2*i] = 2*i+2
7.times ->(i)
  id = 7-i
  info[id*2] = id
  info[id*2+1] = id == 7 ? 4 : (id > 4 ? 2 : 1)
  status[id] = id > 4 ? 2 : 1
  slots[id] = i+1
  occupants[i] = id
slots[1] = 0
drawn = tu_cluster_draw(links,info,status,slots,occupants,used,6,1,7,stack,mask,0,totals)
raise "Sibling fallback" if drawn != 3 || totals[0] != 12 || totals[1] != 4
raise "Wrong pages" if mask[2] != 102 || mask[3] != 102 || mask[4] != 102 || mask[5] != 0
slots[1] = 7
drawn = tu_cluster_draw(links,info,status,slots,occupants,used,7,2,7,stack,mask,1,totals)
raise "Detailed" if drawn != 4 || totals[0] != 10 || totals[1] != 4 || mask[2] != 0 || mask[6] != 48
raise "Evicted a wanted page" if tu_cluster_victim(occupants,used,status,7) != -1
status[1] = 0
status[2] = 0
raise "Tie order" if tu_cluster_victim(occupants,used,status,7) != 5
used[6] = 1
raise "Oldest" if tu_cluster_victim(occupants,used,status,7) != 6
<< "PASS complete sibling cuts, tint, active mask clearing, least-recent eviction and ties"
