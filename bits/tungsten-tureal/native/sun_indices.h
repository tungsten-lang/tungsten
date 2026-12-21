// Solid sun and local depth passes consume positions and wind tags.
// Keep the primary vertex streams untouched. A separate VAO borrows
// positions and colors and owns only a short index per original corner.
static void release_sun_indices(Batch *b) {
    if(b->sun_vao) rlUnloadVertexArray(b->sun_vao);
    if(b->sun_ebo) rlUnloadVertexBuffer(b->sun_ebo);
    b->sun_vao=b->sun_ebo=0;
}

static void index_sun(Batch *b,const float *positions,const unsigned char *colors) {
    Mesh m=b->mesh;
    if(m.vertexCount>UINT16_MAX || b->segment_count<2 || !m.vaoId ||
       !m.vboId || !m.vboId[0] || !m.vboId[3]) return;
    uint16_t *indices=MemAlloc(m.vertexCount*sizeof(uint16_t));
    if(!indices) return;
    // Direct-mapped lookup. A collision only misses a reuse opportunity.
    // Keep references local so cell culling cannot invalidate a corner.
    uint16_t last[1024]={0};
    int shared=0;
    for(int j=0;j<b->segment_count;j++) {
        Segment *part=&b->segments[j];
        part->shared=0;
        for(int i=part->first;i<part->end;i++) {
            uint32_t v[3];
            memcpy(v,positions+3*i,sizeof v);
            unsigned char tag=colors[4*i+3];
            uint32_t hash=v[0]*73856093u ^ v[1]*19349663u ^ v[2]*83492791u ^ tag*2654435761u;
            int key=hash>>22, old=last[key]-1;
            if(old>=part->first && colors[4*old+3]==tag && !memcmp(positions+3*old,v,sizeof v)) {
                indices[i]=old;
                part->shared++;
            } else {
                last[key]=i+1;
                indices[i]=i;
            }
        }
        shared+=part->shared;
    }
    if(shared>m.vertexCount/4) {
        b->sun_vao=rlLoadVertexArray();
        if(b->sun_vao && rlEnableVertexArray(b->sun_vao)) {
            rlEnableVertexBuffer(m.vboId[0]);
            rlSetVertexAttribute(0,3,RL_FLOAT,false,0,0);
            rlEnableVertexAttribute(0);
            rlEnableVertexBuffer(m.vboId[3]);
            rlSetVertexAttribute(3,4,RL_UNSIGNED_BYTE,true,0,0);
            rlEnableVertexAttribute(3);
            b->sun_ebo=rlLoadVertexBufferElement(indices,m.vertexCount*sizeof(uint16_t),false);
            rlDisableVertexBuffer();
            rlDisableVertexArray();
        }
        if(!b->sun_ebo) release_sun_indices(b);
    }
    MemFree(indices);
}
