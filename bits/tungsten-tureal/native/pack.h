// Concatenate static procedural streams into one draw. Keep each cell's
// local bounds and original vertex order within the supplied slot list.
// The source meshes stay live for editing, picking and lighting passes.
V w_tu_pack(V handle,V target,V sources,V budget) {
    Assets *a=assets(handle);
    int dst=I(target), limit=I(budget);
    if(!w_is_array(sources) || w_as_array(sources)->size>65536 || limit<0) return W_NIL;
    Batch *out=mesh_slot(a,dst);
    if(!out || (!out->packed && (out->mesh.vertexCount || out->pages))) return W_NIL;
    int n=w_as_array(sources)->size;
    int vertices=0,cells=0;
    for(int j=0;j<n;j++) {
        V id=w_array_get(sources,w_int(j));
        if(!w_is_int(id)) return W_NIL;
        int64_t i=w_as_int(id);
        if(i==dst || i<0 || i>=a->count) return W_NIL;
        Batch *b=a->batches+i;
        if(b->pages || b->skin || b->packed) return W_NIL;
        if(!b->mesh.vertexCount) continue;
        if(!b->segment_count || !b->mesh.vboId || b->mesh.indices ||
           b->mesh.vertexCount>limit/36-vertices) return W_NIL;
        for(int k=0;k<4;k++) if(!b->mesh.vboId[k]) return W_NIL;
        vertices+=b->mesh.vertexCount;
        cells+=b->segment_count;
    }
    Batch fresh={0};
    fresh.min_alpha=255;
    unsigned char *data=NULL;
    if(vertices) {
        fresh.segments=MemAlloc(cells*sizeof(Segment));
        data=MemAlloc(vertices*36);
        if(!fresh.segments || !data) goto fail;
        int offset=0;
        for(int j=0;j<n;j++) {
            int id=w_as_int(w_array_get(sources,w_int(j)));
            Batch *b=a->batches+id;
            int length=b->mesh.vertexCount;
            if(!length) continue;
            for(int k=0;k<4;k++) {
                int base=patch_offsets[k],stride=patch_offsets[k+1]-base;
                const void *source;
                if(b->mirror) source=b->mirror+base*length;
                else {
                    rlEnableVertexBuffer(b->mesh.vboId[k]);
                    source=glMapBuffer(GL_ARRAY_BUFFER,GL_READ_ONLY);
                    if(!source) goto fail;
                    a->mirrors.mapped+=(int64_t)length*stride;
                }
                memcpy(data+base*vertices+offset*stride,source,length*stride);
                if(!b->mirror && !glUnmapBuffer(GL_ARRAY_BUFFER)) goto fail;
            }
            for(int i=0;i<b->segment_count;i++) {
                Segment part=b->segments[i];
                part.first+=offset;
                part.end+=offset;
                fresh.segments[fresh.segment_count++]=part;
            }
            extend(&fresh.bounds,b->bounds.min,offset==0);
            extend(&fresh.bounds,b->bounds.max,false);
            fresh.wind|=b->wind;
            if(b->min_alpha<fresh.min_alpha) fresh.min_alpha=b->min_alpha;
            offset+=length;
        }
        rlDisableVertexBuffer();
        if(!upload_streams(&fresh.mesh,data,vertices)) goto fail;
        MemFree(data);
        fresh.packed=true;
    }
    release_batch_mesh(out);
    MemFree(out->segments);
    *out=fresh;
    return w_int(vertices*36);
fail:
    rlDisableVertexBuffer();
    MemFree(data);
    MemFree(fresh.segments);
    return W_NIL;
}
