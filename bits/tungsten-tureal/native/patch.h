// Procedural, non-indexed mesh edits. The draft contains only new vertices.
// A retained segment names a range of the previous upload until commit.
V w_tu_pending_triangles(V handle) {
    return w_int(assets(handle)->draft.triangleCount);
}

V w_tu_copied_triangles(V handle) {
    return w_int(assets(handle)->copied_triangles);
}

V w_tu_retain_segment(V handle,V slot,V index) {
    Assets *a=assets(handle);
    int id=I(slot), n=I(index);
    Batch *b=id>=0 && id<a->count ? &a->batches[id] : NULL;
    if(!b || n<0 || n>=b->segment_count || b->mesh.vertices || b->skin ||
       b->packed || !b->mesh.vaoId || !b->mesh.vboId || a->weighted || a->draft.vertexCount!=a->segment ||
       (a->retained_slot && a->retained_slot!=id+1)) {
        w_raise(w_string("Expected a static segment in the same mesh slot"));
        return W_NIL;
    }
    Segment part=b->segments[n];
    part.retained=true;
    append_segment(a,part);
    a->retained_slot=id+1;
    return W_NIL;
}

// Limit persistent CPU copies to explicitly opted-in, compact meshes.
static const int patch_offsets[]={0,12,20,32,36};
static unsigned char *mesh_mirror(int vertices,int limit) {
    if(vertices>0 && vertices<=limit/36) return MemAlloc(36*vertices);
    return NULL;
}

V w_tu_reserve_mirrors(V handle,V bytes) {
    Assets *a=assets(handle);
    a->mirrors.limit=I(bytes);
    for(int j=a->count-1;j>=0 && a->mirrors.bytes>a->mirrors.limit;j--)
        release_mirror(&a->batches[j]);
    return w_int(a->mirrors.bytes);
}

V w_tu_mirror_bytes(V handle) { return w_int(assets(handle)->mirrors.bytes); }
V w_tu_mapped_bytes(V handle) { return w_int(assets(handle)->mirrors.mapped); }

V w_tu_optimize_patches(V handle,V enabled) {
    assets(handle)->patch.reference=enabled!=W_TRUE;
    return W_NIL;
}

V w_tu_patch_stats(V handle) {
    PatchStats p=assets(handle)->patch;
    V stats=w_array_new_empty();
    w_array_push(stats,w_int(p.writes));
    w_array_push(stats,w_int(p.bytes));
    w_array_push(stats,w_int(p.skipped));
    w_array_push(stats,w_int(p.resized));
    return stats;
}

static void adopt_mirror(MirrorPool *pool,Batch *b,unsigned char *data,int vertices) {
    if(!data) return;
    b->mirror=data;
    b->pool=pool;
    pool->bytes+=(int64_t)vertices*36;
}

static void mirror_mesh(MirrorPool *pool,Batch *b,Mesh m,int limit) {
    adopt_mirror(pool,b,mesh_mirror(m.vertexCount,limit),m.vertexCount);
    if(!b->mirror) return;
    const void *data[]={m.vertices,m.texcoords,m.normals,m.colors};
    for(int k=0;k<4;k++) {
        int first=patch_offsets[k]*m.vertexCount;
        memcpy(b->mirror+first,data[k],patch_offsets[k+1]*m.vertexCount-first);
    }
}

// Upload the four consecutive arrays assembled by a patch or static pack.
static bool upload_streams(Mesh *mesh,unsigned char *data,int vertices) {
    Mesh fresh={.vertexCount=vertices,.triangleCount=vertices/3,
        .vertices=(float *)data,.texcoords=(float *)(data+12*vertices),
        .normals=(float *)(data+20*vertices),.colors=data+32*vertices};
    UploadMesh(&fresh,false);
    fresh.vertices=fresh.texcoords=fresh.normals=NULL;
    fresh.colors=NULL;
    if(!fresh.vaoId || !fresh.vboId) {
        UnloadMesh(fresh);
        return false;
    }
    *mesh=fresh;
    return true;
}

// When offsets are stable, update only the new ranges. A resize instead
// assembles four complete streams before replacing the old mesh. A single
// upload per stream avoids synchronizing the driver on every little copy.
static bool patch_streams(Assets *a,Batch *b,Batch *source,int vertices,bool relocate) {
    Mesh *m=&source->mesh;
    const void *data[]={a->draft.vertices,a->draft.texcoords,a->draft.normals,a->draft.colors};
    unsigned char *next=relocate ? MemAlloc(vertices*36) : b->mirror;
    if(relocate && !next) return false;
    for(int k=0;k<4;k++) {
        int base=patch_offsets[k], stride=patch_offsets[k+1]-base;
        const unsigned char *old=source->mirror ? source->mirror+base*m->vertexCount : NULL;
        unsigned char *target=next ? next+base*vertices : NULL;
        bool mapped=relocate && !old;
        if(!relocate || mapped) rlEnableVertexBuffer(m->vboId[k]);
        if(mapped) {
            old=glMapBuffer(GL_ARRAY_BUFFER,GL_READ_ONLY);
            if(!old) goto fail;
            a->mirrors.mapped+=(int64_t)m->vertexCount*stride;
        }
        int dest=0;
        for(int j=0;j<a->segment_count;) {
            Segment run=a->draft_segments[j++];
            while(j<a->segment_count) {
                Segment part=a->draft_segments[j];
                if(part.retained!=run.retained || part.first!=run.end) break;
                run.end=part.end;
                j++;
            }
            int bytes=(run.end-run.first)*stride;
            if(relocate || !run.retained) {
                const unsigned char *input=run.retained ? old : data[k];
                input+=run.first*stride;
                // Fog, wind and material edits often leave the other
                // attributes unchanged. Compare the exact destination
                // bytes before scheduling a write to a live buffer.
                if(!relocate && target && !a->patch.reference &&
                   !memcmp(target+dest,input,bytes)) {
                    a->patch.skipped++;
                } else {
                    if(target) memcpy(target+dest,input,bytes);
                    if(!relocate) {
                        glBufferSubData(GL_ARRAY_BUFFER,dest,bytes,input);
                        a->patch.writes++;
                        a->patch.bytes+=bytes;
                    }
                }
            }
            dest+=bytes;
        }
        if(mapped && !glUnmapBuffer(GL_ARRAY_BUFFER)) goto fail;
    }
    rlDisableVertexBuffer();
    if(relocate) {
        if(a->patch.reference || b!=source) {
            Mesh fresh;
            if(!upload_streams(&fresh,next,vertices)) goto fail;
            release_batch_mesh(b);
            b->mesh=fresh;
        } else {
            // The four attributes retain their format. Replace the
            // stores behind the existing VAO after all old reads finish.
            for(int k=0;k<4;k++) {
                int base=patch_offsets[k], stride=patch_offsets[k+1]-base;
                rlEnableVertexBuffer(m->vboId[k]);
                glBufferData(GL_ARRAY_BUFFER,vertices*stride,next+base*vertices,GL_STATIC_DRAW);
            }
            rlDisableVertexBuffer();
            release_mirror(b);
            m->vertexCount=vertices;
            m->triangleCount=vertices/3;
        }
        a->patch.writes+=4;
        a->patch.bytes+=36*vertices;
        a->patch.resized++;
        adopt_mirror(&a->mirrors,b,next,vertices);
    }
    return true;
fail:
    rlDisableVertexBuffer();
    MemFree(next);
    return false;
}

static V patch_mesh(Assets *a,Batch *b,int id,bool pickable,int limit) {
    Batch *source=a->batches+id;
    Mesh *m=&source->mesh;
    if(a->retained_slot!=id+1 || a->segment!=a->draft.vertexCount || pickable ||
       a->weighted || !source->segment_count || !m->vboId || m->vertices) {
        w_raise(w_string("Cannot finish a partial mesh in this slot"));
        return W_NIL;
    }
    bool relocate=b!=source, wind=false;
    unsigned char min_alpha=255;
    BoundingBox box={0};
    int vertices=0;
    for(int j=0;j<a->segment_count;j++) {
        Segment part=a->draft_segments[j];
        int length=part.end-part.first;
        if(length>INT32_MAX/36-vertices || (part.retained && part.end>m->vertexCount)) {
            w_raise(w_string("Invalid mesh patch size"));
            return W_NIL;
        }
        if(part.retained && part.first!=vertices) relocate=true;
        vertices+=length;
        wind|=part.wind;
        if(part.min_alpha<min_alpha) min_alpha=part.min_alpha;
        extend(&box,part.bounds.min,j==0);
        extend(&box,part.bounds.max,false);
    }
    relocate|=vertices!=m->vertexCount;
    if((relocate || a->draft.vertexCount) && !patch_streams(a,b,source,vertices,relocate)) {
        w_raise(w_string("Cannot resize procedural mesh"));
        return W_NIL;
    }
    // Equal-size edits can split a shared corner without moving any ranges.
    // Use the unindexed draw until the next complete upload.
    m=&b->mesh;
    release_sun_indices(b);
    if(b->mirror && vertices>limit/36) release_mirror(b);
    int offset=0;
    for(int j=0;j<a->segment_count;j++) {
        Segment *part=&a->draft_segments[j];
        int size=part->end-part->first;
        part->first=offset;
        offset+=size;
        part->end=offset;
        part->retained=false;
    }
    MemFree(b->segments);
    b->segments=a->draft_segments;
    b->segment_count=a->segment_count;
    b->bounds=box;
    b->wind=wind;
    b->min_alpha=min_alpha;
    m->vertexCount=vertices;
    m->triangleCount=vertices/3;
    if(relocate) a->copied_triangles+=m->triangleCount-a->draft.triangleCount;
    a->draft_segments=NULL;
    a->segment_capacity=a->segment_count=a->segment=a->retained_slot=0;
    a->draft.vertexCount=a->draft.triangleCount=0;
    return w_int(m->triangleCount);
}
