// Immutable ranges in one scene-owned buffer. Each pass is free to cull
// and reorder placements. The key is the complete ordered matrix list,
// independent of mesh, group lifetime, lighting, material and camera.
enum { INSTANCE_BUCKETS=256 };
typedef struct { int first, count; } InstanceRange;
struct InstanceStream {
    unsigned int buffer;
    int used;
    int64_t hits, writes, bytes, wraps;
    InstanceRange entries[INSTANCE_BUCKETS];
    Matrix source[];
};

static void release_instance_stream(Assets *a) {
    InstanceStream *s=a->instance_stream;
    if(!s) return;
    rlUnloadVertexBuffer(s->buffer);
    MemFree(s);
    a->instance_stream=NULL;
}

V w_tu_reserve_instances(V handle,V count) {
    Assets *a=assets(handle);
    int n=I(count);
    if(n<0 || n>65536) {
        w_raise(w_string("Invalid transform reserve"));
        return W_NIL;
    }
    if(n!=a->instance_capacity) {
        release_instance_stream(a);
        a->instance_capacity=n;
    }
    return w_int(n);
}

V w_tu_instance_stats(V handle) {
    Assets *a=assets(handle);
    InstanceStream *s=a->instance_stream;
    V data=w_array_new_empty();
    w_array_push(data,w_int(a->instance_capacity));
    w_array_push(data,w_int(s ? s->used : 0));
    w_array_push(data,w_int(s ? s->hits : 0));
    w_array_push(data,w_int(s ? s->writes : 0));
    w_array_push(data,w_int(s ? s->bytes : 0));
    w_array_push(data,w_int(s ? s->wraps : 0));
    return data;
}

// A collision costs an extra upload. Sampling the endpoints keeps the
// lookup cheap for large groups, with memcmp checking even interior poses.
static unsigned instance_key(const Matrix *world,int count) {
    uint32_t key=count;
    for(int i=0;i<2;i++) {
        uint32_t words[16];
        memcpy(words,world+i*(count-1),sizeof words);
        for(int j=0;j<16;j++) key=(key^words[j])*16777619u;
    }
    return key>>24;
}

static int instance_range(Assets *a,const Matrix *world,int count) {
    int capacity=a->instance_capacity;
    if(count>capacity) return -1;
    InstanceStream *s=a->instance_stream;
    if(!s) {
        s=MemAlloc(sizeof *s+capacity*sizeof(Matrix));
        if(!s) return -1;
        memset(s,0,sizeof *s);
        s->buffer=rlLoadVertexBuffer(NULL,capacity*sizeof(float16),true);
        if(!s->buffer) { MemFree(s); return -1; }
        a->instance_stream=s;
    }
    InstanceRange *entry=s->entries+instance_key(world,count);
    if(entry->count==count && !memcmp(s->source+entry->first,world,count*sizeof(Matrix))) {
        s->hits++;
        return entry->first;
    }
    rlEnableVertexBuffer(s->buffer);
    if(s->used+count>capacity) {
        // Old draws may still be in flight. Orphan their backing store
        // before writing to offset zero and retire every previous range.
        glBufferData(GL_ARRAY_BUFFER,capacity*sizeof(float16),NULL,GL_STREAM_DRAW);
        memset(s->entries,0,sizeof s->entries);
        s->used=0;
        s->wraps++;
    }
    int first=s->used;
    float16 *dest=glMapBufferRange(GL_ARRAY_BUFFER,first*sizeof(float16),count*sizeof(float16),
                                    GL_MAP_WRITE_BIT|GL_MAP_UNSYNCHRONIZED_BIT);
    if(!dest) { rlDisableVertexBuffer(); return -1; }
    for(int k=0;k<count;k++) dest[k]=MatrixToFloatV(world[k]);
    bool ok=glUnmapBuffer(GL_ARRAY_BUFFER);
    rlDisableVertexBuffer();
    if(!ok) {
        release_instance_stream(a);
        return -1;
    }
    memcpy(s->source+first,world,count*sizeof(Matrix));
    *entry=(InstanceRange){first,count};
    s->used+=count;
    s->writes++;
    s->bytes+=count*sizeof(float16);
    return first;
}

static bool draw_instances(Assets *a,Mesh *mesh,Material mat,const Matrix *world,int count,bool depth) {
    // Only use Tureal's four reserved matrix columns. Custom layouts use
    // the original path and never alias joint, tangent or color inputs.
    int loc=mat.shader.locs[SHADER_LOC_VERTEX_INSTANCETRANSFORM];
    if(!mesh->vaoId || loc!=9) return false;
    int first=instance_range(a,world,count);
    if(first<0) return false;
    bind_ranges(mat,MatrixIdentity(),depth);
    rlEnableVertexArray(mesh->vaoId);
    rlEnableVertexBuffer(a->instance_stream->buffer);
    for(int j=0;j<4;j++) {
        rlSetVertexAttribute(loc+j,4,RL_FLOAT,false,sizeof(float16),first*sizeof(float16)+16*j);
        rlSetVertexAttributeDivisor(loc+j,1);
        rlEnableVertexAttribute(loc+j);
    }
    rlDisableVertexBuffer();
    if(mesh->indices) rlDrawVertexArrayElementsInstanced(0,mesh->triangleCount*3,NULL,count);
    else rlDrawVertexArrayInstanced(0,mesh->vertexCount,count);
    // Match DrawMeshInstanced's VAO layout even when the next pass
    // culls the group to a single DrawMesh. Disabling these columns
    // changes vertex evaluation on Apple GL for deformed close-ups.
    // The shader selects matModel for a single draw. Divisor 1 keeps
    // unused columns within the first matrix of the bound range.
    unbind_ranges(mat.shader,depth);
    return true;
}
