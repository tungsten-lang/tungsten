in Tureal

# Scalar emitters for procedural loops. Keep intermediate positions at
# double precision until the device appends them to the normal mesh draft.
-> tu_face(handle,ax,ay,az,bx,by,bz,cx,cy,cz,color) (i64 f64 f64 f64 f64 f64 f64 f64 f64 f64 i64) i64
  ccall("w_tu_triangle",handle,ax,ay,az,bx,by,bz,cx,cy,cz,color)
  1

-> tu_quad(handle,ax,ay,az,bx,by,bz,cx,cy,cz,dx,dy,dz,color) (i64 f64 f64 f64 f64 f64 f64 f64 f64 f64 f64 f64 f64 i64) i64
  tu_face(handle,ax,ay,az,bx,by,bz,cx,cy,cz,color)
  tu_face(handle,cx,cy,cz,dx,dy,dz,ax,ay,az,color)
  2

-> tu_block(handle,x,y,z,w,h,d,color) (i64 f64 f64 f64 f64 f64 f64 i64) i64
  a = x-w*~0.5
  b = x+w*~0.5
  l = z-d*~0.5
  r = z+d*~0.5
  t = y+h
  tu_quad(handle,a,t,l, a,t,r, b,t,r, b,t,l,color)
  tu_quad(handle,a,y,l, a,y,r, a,t,r, a,t,l,color)
  tu_quad(handle,a,y,r, b,y,r, b,t,r, a,t,r,color)
  tu_quad(handle,b,y,r, b,y,l, b,t,l, b,t,r,color)
  tu_quad(handle,b,y,l, a,y,l, a,t,l, b,t,l,color)
  tu_quad(handle,b,y,l, b,y,r, a,y,r, a,y,l,color)
  12

-> tu_taper(handle,x,y,z,bottom,top,h,sides,color) (i64 f64 f64 f64 f64 f64 f64 i64 i64) i64
  k = 0
  ax = x + bottom
  az = z
  bx = x + top
  bz = z
  while k < sides
    k += 1
    angle = ~6.28318530718 * k / sides
    co = Math.cos(angle)
    si = Math.sin(angle)
    cx = x + bottom * co
    cz = z + bottom * si
    dx = x + top * co
    dz = z + top * si
    tu_face(handle, ax, y, az, bx, y + h, bz, cx, y, cz, color) if bottom > 0
    if top > 0
      tu_face(handle, cx, y, cz, bx, y + h, bz, dx, y + h, dz, color)
      tu_face(handle, x, y + h, z, dx, y + h, dz, bx, y + h, bz, color)
    ax = cx
    az = cz
    bx = dx
    bz = dz
  sides*((bottom > 0 ? 1 : 0)+(top > 0 ? 2 : 0))

# Stream triangles into one static GPU buffer per batch. All faces are
# counterclockwise when viewed from the outside. Colors use RRGGBBAA.
+ Mesh
  ro :handle
  rw :recorder

  -> new(@handle)
    @recorder = nil

  # The current weights apply to each subsequent vertex until upload.
  -> weights(i,wi = ~1.0,j = 0,wj = ~0.0,k = 0,wk = ~0.0,l = 0,wl = ~0.0)
    ccall("w_tu_weights",@handle,i,wi,j,wj,k,wk,l,wl)

  # Override one corner of the last weighted triangle. Adjacent faces
  # can share the same blend at a seam, even on an unindexed mesh.
  -> corner_weights(corner,i,wi = ~1.0,j = 0,wj = ~0.0,k = 0,wk = ~0.0,l = 0,wl = ~0.0)
    ccall("w_tu_corner_weights",@handle,corner,i,wi,j,wj,k,wk,l,wl)

  -> tri(a, b, c, color)
    ccall("w_tu_triangle", @handle, a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2], color)

  -> quad(a, b, c, d, color)
    tri(a, b, c, color)
    tri(c, d, a, color)

  -> smooth_tri(a,b,c,color,u,v,w)
    tri(a,b,c,color)
    ccall("w_tu_normals",@handle,u[0],u[1],u[2],v[0],v[1],v[2],w[0],w[1],w[2])

  -> block(x,y,z,w,h,d,color)
    tu_block(@handle,x,y,z,w,h,d,color)
    nil

  -> taper(x,y,z,bottom,top,h,sides,color)
    tu_taper(@handle,x,y,z,bottom,top,h,sides,color)
    nil

  # Call once per logical part of a batch, including empty parts.
  # The first part starts at the previous upload.
  -> segment_bounds(wind = false,cell = -1)
    ccall("w_tu_segment",@handle,wind,cell)

  # Indices count non-empty segments in the previous upload of this slot.
  # Reuse is restricted to static, non-pickable batches.
  -> retain_segment(slot,index)
    raise "Cannot record a partial mesh" if @recorder != nil
    ccall("w_tu_retain_segment",@handle,slot,index)

  -> pending_triangles
    ccall("w_tu_pending_triangles",@handle)

  # The pool counts persistent CPU copies of editable vertex streams.
  # Lowering its limit can release copies without changing geometry.
  -> reserve_mirrors(bytes)
    raise "Invalid mesh copy budget" if type(bytes) != "Int" || bytes < 0 || bytes > 2147483647
    ccall("w_tu_reserve_mirrors",@handle,bytes)

  -> mirror_bytes
    ccall("w_tu_mirror_bytes",@handle)

  # Cumulative bytes mapped for packing and resizing. A driver may
  # transfer less than the size of the mapped range.
  -> mapped_bytes
    ccall("w_tu_mapped_bytes",@handle)

  -> optimize_patches(enabled)
    ccall("w_tu_optimize_patches",@handle,enabled)

  -> patch_stats
    ccall("w_tu_patch_stats",@handle)

  -> copied_triangles
    ccall("w_tu_copied_triangles",@handle)

  # An immutable draw copy of segmented meshes in the same coordinate
  # space. The caller owns invalidation. An empty list frees the copy.
  -> pack(slot,sources,budget)
    return nil if type(slot) != "Int" || slot < 0 || slot >= 65536
    return nil if type(budget) != "Int" || budget < 0 || budget > 2147483647
    return nil if @recorder != nil && sources.size > 0
    ccall("w_tu_pack",@handle,slot,sources,budget)

  # Optionally cache up to mirror_limit bytes for an editable batch.
  # This saves a GPU readback when the number of vertices changes.
  # index_sun adds a 16-bit element buffer for shared shadow corners.
  -> upload(slot, pickable = false, mirror_limit = 0, index_sun = false)
    @recorder.store(slot,ccall("w_tu_draft",@handle)) if @recorder != nil
    ccall("w_tu_upload", @handle, slot, pickable, mirror_limit, index_sun,-1)

  -> check_versions(first,second)
    raise "Cannot record a version change" if @recorder != nil
    raise "Expected distinct mesh slots" if type(first) != "Int" || type(second) != "Int" || first == second
    raise "Invalid mesh slot" if first < 0 || first >= 65536 || second < 0 || second >= 65536

  # Finish an edit in a new slot, leaving the original ready for reuse.
  # Retained ranges still refer to the source, as in an in-place patch.
  -> branch(source,slot,mirror_limit = 0)
    check_versions(source,slot)
    raise "Invalid mesh copy budget" if type(mirror_limit) != "Int" || mirror_limit < 0 || mirror_limit > 2147483647
    ccall("w_tu_upload",@handle,slot,false,mirror_limit,false,source)

  -> exchange(first,second)
    check_versions(first,second)
    raise "Expected two static mesh versions" if !ccall("w_tu_exchange",@handle,first,second)

  -> sun_index_bytes(slot)
    ccall("w_tu_sun_bytes",@handle,slot)

  -> page_buffer(slot,capacity,limit)
    ccall("w_tu_page_buffer",@handle,slot,capacity,limit)

  -> page_multidraw(slot,enabled)
    raise "Missing page buffer" if !ccall("w_tu_page_multidraw",@handle,slot,enabled)

  -> page_cut(slot,mask,row = 0)
    raise "Incomplete page buffer" if !ccall("w_tu_page_cut",@handle,slot,mask,row,false)

  -> terrain_cut(slot,order)
    raise "Invalid terrain order" if !ccall("w_tu_page_cut",@handle,slot,order,0,true)

  -> page(slot,bytes,x,z,span,height,level,index = -1)
    raise "Cannot upload terrain page" if !ccall("w_tu_page",@handle,slot,bytes,x,z,span,0,height,level,index)
