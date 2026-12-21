// Accelerate repeated selections of a streamed mesh. The source VBO is
// still authoritative. A missing accelerator can always use its original
// base-vertex ranges, including in the middle of a frame.
enum { INDEX_GROUP=8, INDEX_WINDOWS=4096/INDEX_GROUP, INDEX_ENTRIES=4096, INDEX_WAYS=4 };
typedef struct IndexSource {
    int references;
    uint32_t elements[];
} IndexSource;

typedef struct {
    uint64_t revision;
    uint32_t mask;
    int group,first;
} IndexEntry;

typedef struct IndexCache {
    unsigned int buffer;
    bool enabled,audit;
    int64_t checked;
    int capacity,used;
    int64_t sources,ranges,hits,writes,bytes,wraps,fallbacks,host;
    IndexEntry entries[INDEX_ENTRIES];
    uint8_t replacement[INDEX_ENTRIES/INDEX_WAYS];
    GLsizei counts[INDEX_WINDOWS];
    const void *offsets[INDEX_WINDOWS];
} IndexCache;

// A dedicated range can be referenced by a live slot and the retained
// directory. Each reference is released separately, including on teardown.
static void drop_index_source(IndexCache *c,PageSlot *page) {
    if(page->source && --page->source->references==0) {
        c->host-=sizeof(IndexSource)+12*page->triangles;
        MemFree(page->source);
    }
    page->source=NULL;
}

static void save_index_source(PageBuffer *t,PageSlot *page,const char *raw) {
    IndexCache *c=t->cache;
    if(!c) return;
    int count=page->triangles*3;
    size_t size=sizeof(IndexSource)+sizeof(uint32_t)*count;
    IndexSource *src=MemAlloc(size);
    if(!src) return;
    src->references=1;
    c->host+=size;
    for(int i=0;i<count;i++) {
        uint16_t k;
        memcpy(&k,raw+2*i,sizeof k);
        src->elements[i]=page->base+k;
    }
    page->source=src;
}

static void release_index_cache(PageBuffer *t) {
    IndexCache *c=t->cache;
    if(!c) return;
    for(int i=0;i<t->capacity;i++) drop_index_source(c,&t->slots[i]);
    for(int i=0;i<t->retained;i++) drop_index_source(c,&t->saved[i]);
    glDeleteBuffers(1,&c->buffer);
    MemFree(c);
}

V w_tu_index_cache(V handle,V slot_id,V limit) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    PageBuffer *t=batch ? batch->pages : NULL;
    int bytes=I(limit);
    if(!t || !t->bytes || t->cache || bytes<4 || bytes%4) return W_FALSE;
    if(t->mapped) return W_FALSE;
    IndexCache *c=MemAlloc(sizeof *c);
    if(!c) return W_FALSE;
    memset(c,0,sizeof *c);
    glGenBuffers(1,&c->buffer);
    if(!c->buffer) { MemFree(c); return W_FALSE; }
    glBindBuffer(GL_COPY_WRITE_BUFFER,c->buffer);
    glBufferData(GL_COPY_WRITE_BUFFER,bytes,NULL,GL_STREAM_DRAW);
    GLint actual=0;
    glGetBufferParameteriv(GL_COPY_WRITE_BUFFER,GL_BUFFER_SIZE,&actual);
    glBindBuffer(GL_COPY_WRITE_BUFFER,0);
    if(actual!=bytes) { glDeleteBuffers(1,&c->buffer); MemFree(c); return W_FALSE; }
    c->capacity=bytes/4;
    c->enabled=true;
    t->cache=c;
    // Enabling the accelerator on a warm scene is a one-time read.
    // Mirror only the indices. The VBO still owns all vertex attributes.
    if(t->slots[0].loaded) {
        glBindBuffer(GL_COPY_READ_BUFFER,t->vertices);
        const char *raw=glMapBufferRange(GL_COPY_READ_BUFFER,0,t->bytes,GL_MAP_READ_BIT);
        if(raw) {
            for(int i=0;i<t->retained+t->capacity;i++) {
                PageSlot *p=i<t->retained ? t->saved+i : t->slots+(i-t->retained);
                if(!p->loaded) continue;
                if(i>=t->retained && p->backing) {
                    p->source=t->saved[p->backing-1].source;
                    if(p->source) p->source->references++;
                } else save_index_source(t,p,raw+36*(p->base+p->vertices));
            }
            if(!glUnmapBuffer(GL_COPY_READ_BUFFER)) raw=NULL;
        }
        glBindBuffer(GL_COPY_READ_BUFFER,0);
        if(!raw) {
            release_index_cache(t);
            t->cache=NULL;
            return W_FALSE;
        }
    }
    return W_TRUE;
}

V w_tu_index_mode(V handle,V slot_id,V enabled) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    PageBuffer *t=batch ? batch->pages : NULL;
    if(!t || !t->cache) return W_FALSE;
    t->cache->enabled=enabled==W_TRUE;
    return W_TRUE;
}

V w_tu_index_stats(V handle,V slot_id) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    PageBuffer *t=batch ? batch->pages : NULL;
    if(!t || !t->cache) return W_NIL;
    IndexCache *c=t->cache;
    V stats=w_array_new_empty();
    w_array_push(stats,w_int(c->sources));
    w_array_push(stats,w_int(c->ranges));
    w_array_push(stats,w_int(c->hits));
    w_array_push(stats,w_int(c->writes));
    w_array_push(stats,w_int(c->bytes));
    w_array_push(stats,w_int(c->wraps));
    w_array_push(stats,w_int(c->fallbacks));
    w_array_push(stats,w_int(c->host+sizeof *c));
    return stats;
}

typedef struct {
    IndexEntry key;
    int begin,end,bucket;
} IndexRequest;

static void reset_index_list(IndexCache *c) {
    c->used=0;
    memset(c->entries,0,sizeof c->entries);
}

// Offline check only. Read both GPU buffers and compare the effective
// vertex index of every corner, independently of the CPU source copy.
V w_tu_audit_indices(V handle,V slot_id,V enabled) {
    Batch *batch=mesh_slot(assets(handle),I(slot_id));
    PageBuffer *t=batch ? batch->pages : NULL;
    if(!t || !t->cache) return W_NIL;
    t->cache->audit=enabled==W_TRUE;
    return w_int(t->cache->checked);
}

static bool verify_index_list(PageBuffer *t,const int *ids,const IndexRequest *blocks,int n) {
    IndexCache *c=t->cache;
    glBindBuffer(GL_COPY_READ_BUFFER,t->vertices);
    const uint16_t *src=glMapBufferRange(GL_COPY_READ_BUFFER,0,t->bytes,GL_MAP_READ_BIT);
    const uint32_t *dest=glMapBufferRange(GL_ELEMENT_ARRAY_BUFFER,0,4*c->used,GL_MAP_READ_BIT);
    bool ok=src && dest;
    for(int i=0;ok && i<n;i++) {
        const IndexRequest *r=blocks+i;
        int k=r->key.first;
        for(int j=r->begin;ok && j<r->end;j++) {
            PageSlot *p=t->slots+ids[j];
            int at=18*(p->base+p->vertices);
            for(int a=0;a<3*p->triangles;a++) {
                if(k>=c->used || dest[k++]!=(uint32_t)(p->base+src[at+a])) { ok=false; break; }
            }
        }
        if(k-r->key.first!=c->counts[i]) ok=false;
        if(ok) c->checked+=c->counts[i];
    }
    if(dest && !glUnmapBuffer(GL_ELEMENT_ARRAY_BUFFER)) ok=false;
    if(src && !glUnmapBuffer(GL_COPY_READ_BUFFER)) ok=false;
    glBindBuffer(GL_COPY_READ_BUFFER,0);
    return ok;
}

// Slot IDs are strictly increasing, also after motion-history filtering.
// The mask and group identify the exact ordered slots. Every installation
// and restoration gets a fresh, monotonically increasing revision, so a
// change to ANY selected slot increases the maximum for the same mask.
static bool draw_index_list(PageBuffer *t,int count,const int *ids) {
    IndexCache *c=t->cache;
    IndexRequest blocks[INDEX_WINDOWS];
    int n=0,total=0,missing=0;
    for(int i=0;i<count;) {
        int group=ids[i]/INDEX_GROUP,begin=i,amount=0;
        uint32_t mask=0;
        uint64_t revision=0;
        do {
            int id=ids[i++];
            PageSlot *page=t->slots+id;
            if(!page->source) return false;
            mask|=1u<<(id%INDEX_GROUP);
            if(revision<page->revision) revision=page->revision;
            amount+=3*page->triangles;
        } while(i<count && ids[i]/INDEX_GROUP==group);
        if(amount>c->capacity-total) return false;
        total+=amount;
        uint32_t hash=(mask^(group*0x9e3779b9u))*0x85ebca6bu;
        int bucket=(hash^(hash>>16))&(INDEX_ENTRIES/INDEX_WAYS-1);
        int first=-1;
        for(int way=0;way<INDEX_WAYS;way++) {
            IndexEntry *entry=&c->entries[INDEX_WAYS*bucket+way];
            if(entry->mask==mask && entry->group==group && entry->revision==revision) {
                first=entry->first;
                break;
            }
        }
        if(first<0) missing+=amount;
        blocks[n]=(IndexRequest){{revision,mask,group,first},begin,i,bucket};
        c->counts[n++]=amount;
    }
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,c->buffer);
    if(missing>c->capacity-c->used) {
        // Retire the entire store. In-flight draws keep their old backing.
        glBufferData(GL_ELEMENT_ARRAY_BUFFER,4*c->capacity,NULL,GL_STREAM_DRAW);
        reset_index_list(c);
        c->wraps++;
        for(int b=0;b<n;b++) blocks[b].key.first=-1;
        missing=total;
    }
    if(missing) {
        // Map only the unused suffix once per placement. No submitted
        // draw can reference this storage yet.
        int writes=0;
        uint32_t *out=glMapBufferRange(GL_ELEMENT_ARRAY_BUFFER,4*c->used,4*missing,
                                      GL_MAP_WRITE_BIT|GL_MAP_UNSYNCHRONIZED_BIT);
        if(!out) { glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,t->vertices); return false; }
        for(int b=0;b<n;b++) {
            IndexRequest *r=&blocks[b];
            if(r->key.first>=0) continue;
            r->key.first=c->used;
            for(int j=r->begin;j<r->end;j++) {
                PageSlot *p=t->slots+ids[j];
                int size=3*p->triangles;
                memcpy(out,p->source->elements,4*size);
                out+=size;
                c->used+=size;
            }
            unsigned way=c->replacement[r->bucket]++%INDEX_WAYS;
            c->entries[INDEX_WAYS*r->bucket+way]=r->key;
            writes++;
        }
        if(!glUnmapBuffer(GL_ELEMENT_ARRAY_BUFFER)) {
            reset_index_list(c);
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,t->vertices);
            c->enabled=false;
            return false;
        }
        c->bytes+=4*missing;
        c->writes+=writes;
        c->hits+=n-writes;
    } else c->hits+=n;
    for(int b=0;b<n;b++)
        c->offsets[b]=(const void *)(uintptr_t)(4*blocks[b].key.first);
    if(c->audit && !verify_index_list(t,ids,blocks,n)) {
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,t->vertices);
        w_raise(w_string("Packed index mismatch"));
        return false;
    }
    glMultiDrawElements(GL_TRIANGLES,c->counts,GL_UNSIGNED_INT,c->offsets,n);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,t->vertices);
    c->ranges+=n;
    return true;
}
