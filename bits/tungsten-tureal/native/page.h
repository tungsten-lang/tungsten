// One immutable 16-bit index pattern serves all 33 x 33 height pages,
// including skirts. Page offsets address a single interleaved vertex VBO.
enum { TU_EDGE=33, TU_GRID=TU_EDGE*TU_EDGE, TU_BORDER=128,
       TU_VERTS=TU_GRID+TU_BORDER, TU_TRIS=2048+2*TU_BORDER, TU_INDICES=3*TU_TRIS };
typedef struct {
    Vector3 position,normal;
    Vector2 uv;
    Color color;
} PageVertex;
typedef struct {
    BoundingBox bounds;
    uint64_t revision;
    struct IndexSource *source;
    int base,vertices,triangles,backing;
    unsigned char tint;
    bool loaded;
} PageSlot;
typedef struct {
    BoundingBox bounds;
    int start,count;
} PageCut;
struct PageBuffer {
    unsigned vao,vertices,indices;
    int capacity,visible;
    PageCut *cuts;
    int cut_count,cut_capacity,selection_capacity;
    int bytes; // Zero for a heightfield with shared index topology.
    bool separate,colors;
    PageSlot *slots,*saved;
    struct IndexCache *cache;
    int retained;
    bool map_writes;
    unsigned char *mapped;
    int *selection,*ids;
    GLsizei *sizes;
    GLint *bases;
    const void **offsets;
};

_Static_assert(sizeof(PageVertex)==36 && offsetof(PageVertex,color)==32,"TMG1 layout");
#include "page_indices.h"

// TMG1 payloads are little-endian packed vertices and uint16 indices.
// Validate the whole payload before replacing a live slot.
static V upload_cluster(Assets *a,int index,const char *raw,size_t size,int n,int t,int idx,int offset) {
    const uint16_t little=1;
    if(n<3 || n>65535 || t<1 || t>65535 || size!=36u*n+6u*t || !*(const uint8_t *)&little)
        return W_FALSE;
    Batch *slot=mesh_slot(a,index);
    if(!slot) return W_FALSE;
    for(int i=0;i<t*3;i++) {
        uint16_t index;
        memcpy(&index,raw+n*36+i*2,2);
        if(index>=n) return W_FALSE;
    }
    BoundingBox box={0};
    for(int i=0;i<n;i++) {
        float v[8];
        memcpy(v,raw+36*i,sizeof v);
        for(int j=0;j<8;j++) if(!isfinite(v[j]) || fabsf(v[j])>1.e12f) return W_FALSE;
        extend(&box,(Vector3){v[0],v[1],v[2]},i==0);
    }
    if(offset>=0) {
        PageBuffer *pool=slot->pages;
        if(!pool || !pool->bytes || idx<0 || idx>=pool->capacity || offset%36 ||
           (size_t)offset+size>pool->bytes) return W_FALSE;
        // Map lazily, only after validation and only on the first real
        // miss. Synchronize with prior draws, preserving untouched pages.
        if(pool->map_writes && !pool->mapped) {
            glBindBuffer(GL_ARRAY_BUFFER,pool->vertices);
            pool->mapped=glMapBufferRange(GL_ARRAY_BUFFER,0,pool->bytes,
                GL_MAP_WRITE_BIT|GL_MAP_FLUSH_EXPLICIT_BIT);
            if(!pool->mapped) pool->map_writes=false;
        }
        if(pool->mapped) {
            memcpy(pool->mapped+offset,raw,size);
            glFlushMappedBufferRange(GL_ARRAY_BUFFER,offset,size);
        } else {
            rlUpdateVertexBuffer(pool->vertices,raw,(int)size,offset);
            rlDisableVertexBuffer();
        }
        drop_index_source(pool->cache,&pool->slots[idx]);
        pool->slots[idx]=(PageSlot){.bounds=box,.loaded=true,.revision=++a->revision,
            .base=offset/36,.vertices=n,.triangles=t};
        save_index_source(pool,&pool->slots[idx],raw+n*36);
        return W_TRUE;
    }
    Mesh m={.vertexCount=n,.triangleCount=t};
    m.vertices=MemAlloc(n*12);
    m.normals=MemAlloc(n*12);
    m.texcoords=MemAlloc(n*8);
    m.colors=MemAlloc(n*4);
    m.indices=MemAlloc(t*6);
    if(!m.vertices || !m.normals || !m.texcoords || !m.colors || !m.indices) goto fail;
    memcpy(m.indices,raw+n*36,t*6);
    for(int i=0;i<n;i++) {
        memcpy(m.vertices+3*i,raw+36*i,12);
        memcpy(m.normals+3*i,raw+36*i+12,12);
        memcpy(m.texcoords+2*i,raw+36*i+24,8);
        memcpy(m.colors+4*i,raw+36*i+32,4);
    }
    UploadMesh(&m,false);
    if(!m.vaoId) goto fail;
    MemFree(m.vertices); m.vertices=NULL;
    MemFree(m.normals); m.normals=NULL;
    MemFree(m.texcoords); m.texcoords=NULL;
    MemFree(m.colors); m.colors=NULL;
    release_batch_mesh(slot);
    MemFree(slot->segments);
    free_skin(slot->skin);
    *slot=(Batch){.mesh=m,.bounds=box};
    return W_TRUE;
fail:
    UnloadMesh(m);
    return W_FALSE;
}

V w_tu_cluster_writes(V handle,V slot_id,V enable) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    PageBuffer *t=batch ? batch->pages : NULL;
    if(!t || !t->bytes) return W_FALSE;
    t->map_writes=enable==W_TRUE;
    if(!t->map_writes && t->mapped) {
        glBindBuffer(GL_ARRAY_BUFFER,t->vertices);
        bool ok=glUnmapBuffer(GL_ARRAY_BUFFER);
        glBindBuffer(GL_ARRAY_BUFFER,0);
        t->mapped=NULL;
        return YES(ok);
    }
    return W_TRUE;
}

V w_tu_cluster(V handle,V slot_id,V payload,V vertices,V triangles,V idx,V offset) {
    const char *raw;
    char small[6];
    size_t size;
    w_str_data(payload,small,&raw,&size);
    return upload_cluster(assets(handle),I(slot_id),raw,size,I(vertices),I(triangles),I(idx),I(offset));
}

static void free_pages(PageBuffer *t) {
    release_index_cache(t);
    if(t->vao) rlUnloadVertexArray(t->vao);
    if(t->vertices) rlUnloadVertexBuffer(t->vertices);
    if(t->indices) rlUnloadVertexBuffer(t->indices);
    MemFree(t->slots);
    MemFree(t->saved);
    MemFree(t->cuts);
    MemFree(t->selection);
    MemFree(t->ids);
    MemFree(t->sizes);
    MemFree(t->bases);
    MemFree(t->offsets);
    MemFree(t);
}

static int border_vertex(int i) {
    switch(i/32) {
        case 0: return i;
        case 1: return 32+TU_EDGE*(i-32);
        case 2: return TU_GRID-1-(i-64);
        default: return TU_EDGE*(128-i);
    }
}

static void page_topology(unsigned short *indices) {
    for(int j=0;j<32;j++) for(int i=0;i<32;i++) {
        int k=j*TU_EDGE+i;
        unsigned short tri[]={k,k+TU_EDGE,k+1, k+1,k+TU_EDGE,k+TU_EDGE+1};
        memcpy(indices,tri,sizeof tri);
        indices+=6;
    }
    for(int i=0;i<TU_BORDER;i++) {
        int next=(i+1)%TU_BORDER;
        int a=border_vertex(i),b=border_vertex(next),c=TU_GRID+i,d=TU_GRID+next;
        unsigned short tri[]={a,b,c, c,b,d};
        memcpy(indices,tri,sizeof tri);
        indices+=6;
    }
}

static void page_attribute(int index,int width,int type,int offset) {
    rlSetVertexAttribute(index,width,type,type==GL_UNSIGNED_BYTE,sizeof(PageVertex),offset);
    rlEnableVertexAttribute(index);
}

static bool allocate_pages(Batch *batch,int n,int bytes,int retained) {
    if(!batch) return false;
    unsigned short pattern[TU_INDICES];
    int size=bytes ? bytes : (int)(n*TU_VERTS*sizeof(PageVertex));
    PageBuffer *t=MemAlloc(sizeof *t);
    if(!t) return false;
    *t=(PageBuffer){.capacity=n,.bytes=bytes};
    if(retained) {
        t->saved=MemAlloc((size_t)retained*sizeof(PageSlot));
        if(!t->saved) { MemFree(t); return false; }
        memset(t->saved,0,(size_t)retained*sizeof(PageSlot));
        t->retained=retained;
    }
    t->slots=MemAlloc(n*sizeof *t->slots);
    t->ids=MemAlloc(n*sizeof *t->ids);
    t->sizes=MemAlloc(n*sizeof *t->sizes);
    t->bases=MemAlloc(n*sizeof *t->bases);
    t->offsets=MemAlloc(n*sizeof *t->offsets);
    if(!t->slots || !t->ids || !t->sizes || !t->bases || !t->offsets) goto fail;
    memset(t->slots,0,n*sizeof *t->slots);
    for(int i=0;i<n;i++) {
        t->sizes[i]=TU_INDICES;
        t->offsets[i]=NULL;
    }
    t->vao=rlLoadVertexArray();
    if(!t->vao || !rlEnableVertexArray(t->vao)) goto fail;
    t->vertices=rlLoadVertexBuffer(NULL,size,true);
    if(bytes) {
        // The same buffer contains vertex and uint16 index ranges.
        rlEnableVertexBufferElement(t->vertices);
    } else {
        page_topology(pattern);
        t->indices=rlLoadVertexBufferElement(pattern,sizeof pattern,false);
    }
    GLint vertexBytes=0,indexBytes=0;
    glGetBufferParameteriv(GL_ARRAY_BUFFER,GL_BUFFER_SIZE,&vertexBytes);
    glGetBufferParameteriv(GL_ELEMENT_ARRAY_BUFFER,GL_BUFFER_SIZE,&indexBytes);
    bool ok=t->vertices && vertexBytes==size &&
            (bytes ? indexBytes==size : t->indices && indexBytes==sizeof pattern);
    if(ok) {
        page_attribute(0,3,GL_FLOAT,offsetof(PageVertex,position));
        page_attribute(1,2,GL_FLOAT,offsetof(PageVertex,uv));
        page_attribute(2,3,GL_FLOAT,offsetof(PageVertex,normal));
        page_attribute(3,4,GL_UNSIGNED_BYTE,offsetof(PageVertex,color));
    }
    rlDisableVertexArray();
    rlDisableVertexBuffer();
    if(!ok) goto fail;
    release_batch_mesh(batch);
    MemFree(batch->segments);
    free_skin(batch->skin);
    *batch=(Batch){.pages=t};
    return true;
fail:
    free_pages(t);
    return false;
}

V w_tu_cluster_buffer(V handle,V slot_id,V capacity,V size,V retained) {
    int n=I(capacity),bytes=I(size);
    int count=I(retained);
    if(n<1 || n>4096 || bytes<=0 || bytes%36 || count<0 || count>1048575) return W_FALSE;
    return YES(allocate_pages(mesh_slot(assets(handle),I(slot_id)),n,bytes,count));
}

// Dedicated ranges in the pooled VBO are immutable until the scene
// replaces the buffer. A restored logical slot still needs a fresh
// generation so the velocity pass cannot inherit its former occupant.
V w_tu_backing(V handle,V slot_id,V idx,V block,V offset,V restore) {
    Assets *a=assets(handle);
    Batch *batch=mesh_slot(a,I(slot_id));
    PageBuffer *t=batch ? batch->pages : NULL;
    int i=I(idx),b=I(block)-1;
    if(!t || b<0 || b>=t->retained || i<0 || i>=t->capacity) return W_FALSE;
    PageSlot *live=t->slots+i,*saved=t->saved+b;
    PageSlot *from=restore==W_TRUE ? saved : live;
    if(!from->loaded || 36*from->base!=I(offset)) return W_FALSE;
    drop_index_source(t->cache,restore==W_TRUE ? live : saved);
    if(from->source) from->source->references++;
    if(restore==W_TRUE) {
        *live=*saved;
        live->revision=++a->revision;
    } else {
        live->backing=b+1;
        *saved=*live;
    }
    return W_TRUE;
}

// Allocate the complete pool before replacing a scene slot. The optional
// byte ceiling covers the actual vertex and index payloads, not driver
// metadata or the CPU directory. Zero selects the caller's slot budget.
V w_tu_page_buffer(V handle,V slot_id,V capacity,V byte_limit) {
    int n=I(capacity);
    double limit=number(byte_limit);
    unsigned short pattern[TU_INDICES];
    int stride=TU_VERTS*sizeof(PageVertex);
    if(n<1 || n>4096 || !(limit>=0)) return W_NIL;
    if(limit && limit<sizeof pattern+n*stride) {
        if(limit<sizeof pattern+stride) return W_NIL;
        n=(int)((limit-sizeof pattern)/stride);
    }
    if(!allocate_pages(mesh_slot(assets(handle),I(slot_id)),n,0,0)) return W_NIL;
    V result=w_array_new_empty();
    w_array_push(result,w_int(n));
    w_array_push(result,w_int(n*stride+sizeof pattern));
    return result;
}

V w_tu_page_multidraw(V handle,V slot_id,V enabled) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    if(!batch || !batch->pages) return W_FALSE;
    batch->pages->separate=enabled!=W_TRUE;
    return W_TRUE;
}

// Cut zero starts a frame. Append only the selected slot indices for
// subsequent placements. Recorded lights keep an index into this table,
// never a pointer to Tungsten scratch storage or a growable array.
V w_tu_page_cut(V handle,V slot_id,V mask,V row,V ordered) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    if(!batch || !batch->pages) return W_FALSE;
    PageBuffer *t=batch->pages;
    int index=I(row),length=t->capacity;
    const unsigned char *selected=NULL;
    if(ordered==W_TRUE) {
        // The streamer's stable tree order survives eviction and slot
        // reuse. Validate the whole cut before changing its live offsets.
        if(t->bytes || index || !w_is_array(mask) || w_as_array(mask)->size>length) return W_FALSE;
        length=(int)w_as_array(mask)->size;
        memset(t->ids,0,sizeof(*t->ids)*t->capacity);
        for(int j=0;j<length;j++) {
            V value=w_array_get(mask,w_int(j));
            if(!w_is_int(value)) return W_FALSE;
            int64_t i=w_as_int(value);
            if(i<0 || i>=t->capacity || !t->slots[i].loaded || t->ids[i]) return W_FALSE;
            t->ids[i]=1;
        }
    } else {
        if(!w_is_bytes(mask)) return W_FALSE;
        WArray *array=w_as_array(mask);
        if(array->size!=length || index<0 || (index && (!t->bytes || index!=t->cut_count))) return W_FALSE;
        selected=(const unsigned char *)array->slots+array->start;
        for(int i=0;i<length;i++) if(selected[i] && !t->slots[i].loaded) return W_FALSE;
    }
    if(index==t->cut_capacity) {
        t->cut_capacity=index ? index*2 : 1;
        t->cuts=grow_buffer(t->cuts,t->cut_capacity,sizeof(PageCut));
    }
    PageCut *cut=t->cuts+index;
    int start=index ? cut[-1].start+cut[-1].count : 0;
    if(start>INT32_MAX/8-t->capacity) return W_FALSE;
    if(start+t->capacity>t->selection_capacity) {
        t->selection_capacity=index ? 2*(start+t->capacity) : t->capacity;
        t->selection=grow_buffer(t->selection,t->selection_capacity,sizeof(int));
    }
    *cut=(PageCut){.start=start};
    t->cut_count=index+1;
    int vertices=0,triangles=0;
    if(!index) t->colors=false;
    for(int j=0;j<length;j++) {
        if(selected && !selected[j]) continue;
        int i=selected ? j : (int)w_as_int(w_array_get(mask,w_int(j)));
        PageSlot *page=t->slots+i;
        extend(&cut->bounds,page->bounds.min,!cut->count);
        extend(&cut->bounds,page->bounds.max,false);
        vertices+=page->vertices;
        triangles+=page->triangles;
        page->tint=selected ? selected[i] : 1;
        if(t->bytes && page->tint!=102) t->colors=true;
        t->selection[start+cut->count++]=i;
    }
    if(!index) {
        batch->bounds=cut->bounds;
        batch->mesh.vertexCount=vertices;
        batch->mesh.triangleCount=triangles;
    } else {
        extend(&batch->bounds,cut->bounds.min,false);
        extend(&batch->bounds,cut->bounds.max,false);
    }
    return W_TRUE;
}

static float page_sample(const unsigned char *data,int i,float scale) {
    return (data[2*i]+256*data[2*i+1])*scale;
}

// Decode once for both the individual VAO and pooled paths. The halo is
// only used for normals. Skirts close each edge down to the base plane.
V w_tu_page(V handle,V slot_id,V payload,V left,V back,V extent,V bottom,V height,V lod,V index) {
    const char *raw;
    char small[6];
    size_t size;
    w_str_data(payload,small,&raw,&size);
    if(size!=2450 || !(F(extent)>0) || !(F(height)>0)) return W_FALSE;
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    if(!batch) return W_FALSE;
    int idx=I(index);
    PageBuffer *t=batch->pages;
    if(idx < -1 || (idx>=0 && (!t || t->bytes || idx>=t->capacity))) return W_FALSE;
    const unsigned char *data=(const unsigned char *)raw;
    float x=F(left), z=F(back), y=F(bottom), step=F(extent)/32, scale=F(height)/65535;
    Color color={255,255,255,I(lod)};
    PageVertex page[TU_VERTS];
    BoundingBox bounds={0};
    for(int j=0;j<TU_EDGE;j++) for(int i=0;i<TU_EDGE;i++) {
        int k=j*TU_EDGE+i, p=(j+1)*35+(i+1);
        Vector3 pos={x+i*step,y+page_sample(data,p,scale),z+j*step};
        Vector3 normal=Vector3Normalize((Vector3){
            page_sample(data,p-1,scale)-page_sample(data,p+1,scale),2*step,
            page_sample(data,p-35,scale)-page_sample(data,p+35,scale)});
        page[k]=(PageVertex){pos,normal,{pos.x,pos.z},color};
        extend(&bounds,pos,k==0);
    }
    for(int i=0;i<TU_BORDER;i++) {
        page[TU_GRID+i]=page[border_vertex(i)];
        page[TU_GRID+i].position.y=y-.01f;
    }
    bounds.min.y=y-.01f;
    if(idx>=0) {
        rlUpdateVertexBuffer(t->vertices,page,sizeof page,idx*sizeof page);
        rlDisableVertexBuffer();
        t->slots[idx]=(PageSlot){.bounds=bounds,.loaded=true,.revision=++assets(handle)->revision,.base=idx*TU_VERTS,.vertices=TU_VERTS,.triangles=TU_TRIS};
        return W_TRUE;
    }
    Mesh m={.vertexCount=TU_VERTS,.triangleCount=TU_TRIS};
    m.vertices=MemAlloc(3*TU_VERTS*sizeof(float));
    m.normals=MemAlloc(3*TU_VERTS*sizeof(float));
    m.texcoords=MemAlloc(2*TU_VERTS*sizeof(float));
    m.colors=MemAlloc(4*TU_VERTS);
    m.indices=MemAlloc(TU_INDICES*sizeof(unsigned short));
    if(!m.vertices || !m.normals || !m.texcoords || !m.colors || !m.indices) {
        UnloadMesh(m);
        return W_FALSE;
    }
    page_topology(m.indices);
    for(int i=0;i<TU_VERTS;i++) {
        memcpy(m.vertices+3*i,&page[i].position,sizeof(Vector3));
        memcpy(m.normals+3*i,&page[i].normal,sizeof(Vector3));
        memcpy(m.texcoords+2*i,&page[i].uv,sizeof(Vector2));
        memcpy(m.colors+4*i,&page[i].color,sizeof(Color));
    }
    UploadMesh(&m,false);
    if(!m.vaoId) { UnloadMesh(m); return W_FALSE; }
    MemFree(m.vertices); m.vertices=NULL;
    MemFree(m.texcoords); m.texcoords=NULL;
    MemFree(m.normals); m.normals=NULL;
    MemFree(m.colors); m.colors=NULL;
    release_batch_mesh(batch);
    MemFree(batch->segments);
    free_skin(batch->skin);
    *batch=(Batch){.mesh=m,.bounds=bounds};
    return W_TRUE;
}
