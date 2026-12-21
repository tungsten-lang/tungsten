// Retain compact placement history only for the two latest primary views.
// Keys use the original instance index, never the compacted visible index.
typedef struct {
    uint64_t key;
    Matrix world;
    int slot, pose, match, deformer;
    int page_start,page_count;
} Placement;
typedef struct {
    uint64_t revision;
    Vector4 controls;
} MaterialState;
typedef struct {
    Placement *items;
    int count, capacity;
    int *table, mask;
    Palette *poses;
    int pose_capacity;
    float seconds;
    MaterialState *states;
    uint64_t *revisions;
    int pages,page_capacity;
} MotionFrame;
typedef struct {
    Mesh *mesh;
    int placement;
    bool skin, both, wind;
    PageBuffer *pool;
    int start,count;
} MovingMesh;
struct Motion {
    MotionFrame previous, current;
    MovingMesh *draws;
    int count, capacity;
    GLsizei *sizes;
    int *slots;
    GLint *bases;
    const void **offsets;
    int ranges,range_capacity;
    bool tracking;
    Shader shader,paired;
    unsigned int pair_buffer;
    int calls;
};

static void release_motion(Motion *m) {
    if(!m) return;
    MotionFrame *frames[]={&m->previous,&m->current};
    for(int i=0;i<2;i++) {
        MemFree(frames[i]->items);
        MemFree(frames[i]->table);
        MemFree(frames[i]->poses);
        MemFree(frames[i]->states);
        MemFree(frames[i]->revisions);
    }
    if(m->shader.id) UnloadShader(m->shader);
    if(m->paired.id) UnloadShader(m->paired);
    if(m->pair_buffer) glDeleteBuffers(1,&m->pair_buffer);
    MemFree(m->draws);
    MemFree(m->sizes);
    MemFree(m->slots);
    MemFree(m->bases);
    MemFree(m->offsets);
    MemFree(m);
}

V w_tu_motion_shader(V handle,V vs,V fs) {
    Assets *a=assets(handle);
    if(a->motion) return W_TRUE;
    char *vertex=shader_source(vs);
    char *fragment=LoadFileText(str(fs));
    Shader s={0};
    if(vertex && fragment) s=link_material(vertex,fragment);
    Shader pairs=valid_program(s) ? paired_velocity(vertex,fragment) : (Shader){0};
    MemFree(vertex);
    if(fragment) UnloadFileText(fragment);
    if(!IsShaderValid(s) || s.id==rlGetShaderIdDefault()) return W_FALSE;
    a->motion=MemAlloc(sizeof(Motion));
    if(!a->motion) {
        UnloadShader(s);
        if(pairs.id) UnloadShader(pairs);
        return W_FALSE;
    }
    *a->motion=(Motion){.shader=s,.paired=pairs};
    return W_TRUE;
}

static int bucket(uint64_t key,int mask) {
    key^=key>>33;
    key*=UINT64_C(0xff51afd7ed558ccd);
    return (key>>32)&mask;
}

V w_tu_motion_begin(V handle,V reset,V seconds,V reactive) {
    Assets *a=assets(handle);
    Motion *m=a->motion;
    a->watch_blends=reactive==W_TRUE;
    a->has_blends=false;
    m->current.seconds=F(seconds);
    MotionFrame *f=&m->previous;
    if(reset==W_TRUE) f->count=0;
    if(f->count) {
        if(f->mask<2*f->count) {
            int size=64;
            while(size<=2*f->count) size*=2;
            f->table=grow_buffer(f->table,size,sizeof(int));
            f->mask=size-1;
        }
        memset(f->table,0,(f->mask+1)*sizeof(int));
        for(int i=0;i<f->count;i++) {
            int k=bucket(f->items[i].key,f->mask);
            while(f->table[k]) k=(k+1)&f->mask;
            f->table[k]=i+1;
        }
    }
    m->current.count=m->current.pages=m->count=m->ranges=0;
    m->tracking=true;
    return W_NIL;
}

static void track_transform(Motion *m,const DrawCommand *cmd,int instance,Matrix world) {
    MotionFrame *f=&m->current, *old=&m->previous;
    if(f->count==f->capacity) {
        f->capacity=f->capacity ? 2*f->capacity : 64;
        f->items=grow_buffer(f->items,f->capacity,sizeof(Placement));
    }
    uint64_t key=((uint64_t)(unsigned)cmd->motion_id<<32)|(unsigned)instance;
    int match=-1;
    if(old->count) {
        int k=bucket(key,old->mask);
        while(old->table[k]) {
            int j=old->table[k]-1;
            if(old->items[j].key==key) {
                if(old->items[j].slot==cmd->slot) match=j;
                break;
            }
            k=(k+1)&old->mask;
        }
    }
    f->items[f->count++]=(Placement){key,world,cmd->slot,cmd->palette,match,cmd->primitive.deformer,0,0};
}

// Keep one transform per object, with a generation number for each
// visible physical slot. New uploads and pages hidden last frame must
// not inherit the motion of a previous occupant or a coarser cut.
static void track_pages(Motion *m,PageBuffer *pool,int placement) {
    MotionFrame *f=&m->current;
    Placement *p=f->items+placement;
    p->page_start=f->pages;
    p->page_count=pool->capacity;
    f->pages+=pool->capacity;
    if(f->pages>f->page_capacity) {
        f->page_capacity=2*f->pages;
        f->revisions=grow_buffer(f->revisions,f->page_capacity,sizeof *f->revisions);
    }
    uint64_t *stamp=f->revisions+p->page_start;
    memset(stamp,0,pool->capacity*sizeof *stamp);
    for(int j=0;j<pool->visible;j++) {
        int id=pool->ids[j];
        stamp[id]=pool->slots[id].revision;
    }
}

// Snapshot eligible ranges now. A subsequent draw can recull this pool
// for another placement before the velocity pass starts.
static int moving_pages(Motion *m,PageBuffer *pool,const Placement *old) {
    if(old->page_count!=pool->capacity) return 0;
    if(m->ranges+pool->visible>m->range_capacity) {
        int n=m->range_capacity=2*(m->ranges+pool->visible);
        m->sizes=grow_buffer(m->sizes,n,sizeof *m->sizes);
        m->slots=grow_buffer(m->slots,n,sizeof *m->slots);
        m->bases=grow_buffer(m->bases,n,sizeof *m->bases);
        m->offsets=grow_buffer(m->offsets,n,sizeof *m->offsets);
    }
    int start=m->ranges;
    for(int j=0;j<pool->visible;j++) {
        int id=pool->ids[j];
        if(m->previous.revisions[old->page_start+id]!=pool->slots[id].revision) continue;
        int k=m->ranges++;
        m->slots[k]=id;
        m->sizes[k]=pool->sizes[j];
        m->bases[k]=pool->bases[j];
        m->offsets[k]=pool->offsets[j];
    }
    return m->ranges-start;
}

static void track_mesh(Assets *a,Primitive p,int first,int count,bool wind) {
    Motion *m=a->motion;
    if(p.pages) track_pages(m,p.pages,first);
    bool animated=false;
    if(p.deformer) {
        Deformation *d=&a->deformation[p.deformer];
        if(!m->current.states) {
            m->current.states=grow_buffer(NULL,SLOTS,sizeof(MaterialState));
            memset(m->current.states,0,SLOTS*sizeof(MaterialState));
        }
        m->current.states[p.deformer]=(MaterialState){d->revision,d->controls};
        MaterialState *before=m->previous.states ? m->previous.states+p.deformer : NULL;
        if(!before || d->revision!=before->revision) return;
        animated=m->current.seconds!=m->previous.seconds ||
                 memcmp(&d->controls,&before->controls,sizeof(Vector4))!=0;
    }
    for(int i=first;i<first+count;i++) {
        Placement *now=m->current.items+i;
        if(now->match<0) continue;
        Placement *old=m->previous.items+now->match;
        if(now->deformer!=old->deformer) continue;
        bool skin=p.palette>=0;
        if(skin && old->pose<0) continue;
        bool moved=animated || memcmp(&now->world,&old->world,sizeof(Matrix))!=0;
        moved|=wind && m->current.seconds!=m->previous.seconds;
        if(skin) {
            Palette *before=m->previous.poses+old->pose, *after=a->palettes+now->pose;
            if(before->count!=after->count) continue;
            moved|=memcmp(before->joint,after->joint,after->count*sizeof(Bone))!=0;
        }
        if(!moved) continue;
        int start=m->ranges;
        int ranges=p.pages ? moving_pages(m,p.pages,old) : 0;
        if(p.pages && !ranges) continue;
        if(m->count==m->capacity) {
            m->capacity=m->capacity ? 2*m->capacity : 32;
            m->draws=grow_buffer(m->draws,m->capacity,sizeof(MovingMesh));
        }
        m->draws[m->count++]=(MovingMesh){p.mesh,i,skin,p.layer.two_sided,wind,p.pages,start,ranges};
    }
}

// Preserve draw order, especially where cutouts or surfaces meet. A skin
// can share a draw only when BOTH frames refer to the same palettes.
static int velocity_run(Motion *m,int start) {
    const MovingMesh *head=m->draws+start;
    const Placement *a=m->current.items+head->placement;
    int n=1;
    while(n<VELOCITY_LIMIT && start+n<m->count) {
        const MovingMesh *next=m->draws+start+n;
        if(next->pool || next->mesh!=head->mesh || next->both!=head->both ||
           next->skin!=head->skin || next->wind!=head->wind) break;
        const Placement *b=m->current.items+next->placement;
        if(b->deformer!=a->deformer) break;
        if(head->skin && (a->pose!=b->pose ||
           m->previous.items[a->match].pose!=m->previous.items[b->match].pose)) break;
        n++;
    }
    return n;
}

static void upload_velocity(Motion *m,int start,int count) {
    VelocityPair pairs[VELOCITY_LIMIT]={0};
    for(int j=0;j<count;j++) {
        Placement *p=m->current.items+m->draws[start+j].placement;
        pairs[j].current=MatrixToFloatV(p->world);
        pairs[j].previous=MatrixToFloatV(m->previous.items[p->match].world);
    }
    glBindBuffer(GL_UNIFORM_BUFFER,m->pair_buffer);
    glBufferData(GL_UNIFORM_BUFFER,sizeof pairs,pairs,GL_STREAM_DRAW);
    glBindBufferBase(GL_UNIFORM_BUFFER,0,m->pair_buffer);
}

V w_tu_motion_calls(V handle) {
    Motion *m=assets(handle)->motion;
    return w_int(m ? m->calls : 0);
}

static V finish_velocity(Motion *m,int calls,int saved_calls) {
    MotionFrame temp=m->previous;
    m->previous=m->current;
    m->current=temp;
    m->calls=calls;
    return w_int(calls+saved_calls);
}

// Replay just the moving opaque geometry. Test the depth of the already
// shaded sample so occluders and holes in masked materials stay intact.
V w_tu_motion_end(V handle,V direct,V batch,V reuse) {
    Assets *a=assets(handle);
    Motion *m=a->motion;
    m->tracking=false;
    a->watch_blends=false;
    MotionFrame *f=&m->current;
    if(a->pose_count>f->pose_capacity) {
        f->pose_capacity=a->pose_count;
        f->poses=grow_buffer(f->poses,f->pose_capacity,sizeof(Palette));
    }
    if(a->pose_count) memcpy(f->poses,a->palettes,a->pose_count*sizeof(Palette));
    // Keep the actual blank texture for flow inspection. Clear it once
    // after a move or resize. Advance the transforms even on idle frames.
    bool skip=a->velocity_blank && !m->count && reuse==W_TRUE;
    a->velocity_blank=!m->count && reuse==W_TRUE;
    if(skip) return finish_velocity(m,0,0);
    BeginTextureMode(a->targets[6]);
    ClearBackground(BLANK);
    rlDisableColorBlend();
    Shader s={0};
    Material material=base;
    Texture2D saved=material.maps[0].texture;
    material.maps[0].texture=a->targets[1].depth;
    // The velocity program needs just camera depth and the same vertex
    // streams already used by the color pass. Keep them bound across
    // pieces instead of rebuilding material state for each cluster.
    bool fast=direct==W_TRUE && m->count;
    for(int i=0;fast && i<m->count;i++) fast=m->draws[i].pool || m->draws[i].mesh->vaoId!=0;
    if(fast) {
        rlActiveTextureSlot(0);
        rlEnableTexture(a->targets[1].depth.id);
    }
    Vector2 seconds={f->seconds,m->previous.seconds};
    int world=-1,prior=-1,skinLoc=-1,windLoc=-1;
    Placement *current=NULL,*previous=NULL;
    int active=-1,skin=-1,wind=-1,calls=0,saved_calls=0;
    for(int i=0;i<m->count;i++) {
        MovingMesh *d=m->draws+i;
        Placement *now=f->items+d->placement, *old=m->previous.items+now->match;
        int run=1;
        Shader pairs=now->deformer ? a->deformation[now->deformer].paired_velocity : m->paired;
        if(fast && batch==W_TRUE && !d->pool && pairs.id) {
            run=velocity_run(m,i);
            if(run>1 && !m->pair_buffer) {
                glGenBuffers(1,&m->pair_buffer);
                if(!m->pair_buffer) run=1;
            }
        }
        Shader program=run>1 ? pairs : (now->deformer ? a->deformation[now->deformer].velocity : m->shader);
        if(s.id!=program.id) {
            active=now->deformer;
            material.shader=s=program;
            SetShaderValueMatrix(s,GetShaderLocation(s,"rasterVP"),passVP);
            SetShaderValueMatrix(s,GetShaderLocation(s,"currentVP"),a->stableVP);
            SetShaderValueMatrix(s,GetShaderLocation(s,"lastVP"),a->previousVP);
            SetShaderValue(s,GetShaderLocation(s,"lastZ"),&a->previousDepth,SHADER_UNIFORM_VEC4);
            SetShaderValue(s,GetShaderLocation(s,"seconds"),&seconds,SHADER_UNIFORM_VEC2);
            if(active) {
                SetShaderValue(s,GetShaderLocation(s,"deformation"),&f->states[active].controls,SHADER_UNIFORM_VEC4);
                SetShaderValue(s,GetShaderLocation(s,"lastDeformation"),&m->previous.states[active].controls,SHADER_UNIFORM_VEC4);
            }
            world=GetShaderLocation(s,"currentWorld");
            prior=GetShaderLocation(s,"lastWorld");
            skinLoc=GetShaderLocation(s,"useSkin");
            windLoc=GetShaderLocation(s,"useWind");
            current=previous=NULL;
            skin=wind=-1;
            if(fast) {
                int unit=0;
                rlEnableShader(s.id);
                rlSetUniform(s.locs[SHADER_LOC_MAP_ALBEDO],&unit,RL_SHADER_UNIFORM_INT,1);
            }
        }
        // The same placement transforms recur on every streamed piece
        // of a moving object. Only resend the values that changed.
        if(!fast) rlEnableShader(s.id);
        if(run>1) upload_velocity(m,i,run);
        else {
            if(!fast || !current || memcmp(&current->world,&now->world,sizeof(Matrix)))
                rlSetUniformMatrix(world,now->world);
            if(!fast || !previous || memcmp(&previous->world,&old->world,sizeof(Matrix)))
                rlSetUniformMatrix(prior,old->world);
            current=now;
            previous=old;
        }
        if(!fast || skin!=d->skin) {
            skin=d->skin;
            rlSetUniform(skinLoc,&skin,RL_SHADER_UNIFORM_INT,1);
        }
        if(!fast || wind!=d->wind) {
            wind=d->wind;
            rlSetUniform(windLoc,&wind,RL_SHADER_UNIFORM_INT,1);
        }
        if(skin) {
            Palette *p=f->poses+now->pose, *q=m->previous.poses+old->pose;
            rlSetUniform(GetShaderLocation(s,"jointRows[0]"),p->joint,RL_SHADER_UNIFORM_VEC4,3*p->count);
            rlSetUniform(GetShaderLocation(s,"oldRows[0]"),q->joint,RL_SHADER_UNIFORM_VEC4,3*q->count);
        }
        if(d->both) rlDisableBackfaceCulling();
        if(d->pool) {
            if(!fast) {
                int unit=0;
                rlActiveTextureSlot(0);
                rlEnableTexture(a->targets[1].depth.id);
                rlSetUniform(s.locs[SHADER_LOC_MAP_ALBEDO],&unit,RL_SHADER_UNIFORM_INT,1);
            }
            rlEnableVertexArray(d->pool->vao);
            calls+=page_ranges(d->pool,d->count,m->slots+d->start,m->sizes+d->start,m->offsets+d->start,m->bases+d->start);
            if(!fast) {
                rlDisableVertexArray();
                rlDisableTexture();
                rlDisableShader();
            }
        } else if(fast) {
            Mesh *mesh=d->mesh;
            rlEnableVertexArray(mesh->vaoId);
            if(run>1) {
                if(mesh->indices) rlDrawVertexArrayElementsInstanced(0,mesh->triangleCount*3,NULL,run);
                else rlDrawVertexArrayInstanced(0,mesh->vertexCount,run);
                i+=run-1;
                saved_calls+=run-1;
            } else if(mesh->indices) rlDrawVertexArrayElements(0,mesh->triangleCount*3,NULL);
            else rlDrawVertexArray(0,mesh->vertexCount);
        } else DrawMesh(*d->mesh,material,MatrixIdentity());
        if(!d->pool) calls++;
        if(d->both) rlEnableBackfaceCulling();
    }
    if(fast) {
        if(saved_calls) glBindBufferBase(GL_UNIFORM_BUFFER,0,0);
        rlDisableVertexArray();
        rlDisableTexture();
        rlDisableShader();
    }
    material.maps[0].texture=saved;
    rlEnableColorBlend();
    w_tu_target_end();
    return finish_velocity(m,calls,saved_calls);
}
