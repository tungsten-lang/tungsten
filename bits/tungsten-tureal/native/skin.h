// A skin stores vertex influences once. Per-frame traffic is three
// vec4 rows per joint, shared across every instance in a draw.
enum { JOINTS = 64, SKIN_IDS = 13, SKIN_WEIGHTS = 14 };
typedef struct { float id[4], weight[4]; } Influence;
typedef struct { float row[12]; } Bone;
typedef struct { int count; Bone joint[JOINTS]; } Palette;
typedef struct {
    unsigned int buffer;
    int count;
    Influence *vertices;
    bool used[JOINTS];
    BoundingBox box[JOINTS];
} Skin;

static void free_skin(Skin *s) {
    if(!s) return;
    if(s->buffer) rlUnloadVertexBuffer(s->buffer);
    MemFree(s->vertices);
    MemFree(s);
}

static bool normalize_weights(Influence *v,int limit) {
    float total=0;
    for(int k=0;k<4;k++) {
        if(v->weight[k]==0) v->id[k]=0;
        if(!(v->id[k]>=0 && v->id[k]<limit) || floorf(v->id[k])!=v->id[k] || v->weight[k]<0) return false;
        total+=v->weight[k];
    }
    if(!isfinite(total) || total<=0) return false;
    for(int k=0;k<4;k++) v->weight[k]/=total;
    return true;
}

static void extend(BoundingBox *b,Vector3 p,bool first) {
    b->min=first ? p : Vector3Min(b->min,p);
    b->max=first ? p : Vector3Max(b->max,p);
}

static Skin *bind_skin(Mesh mesh,const Influence *input,int count) {
    if(count<1 || count>JOINTS || mesh.vertexCount<=0 || mesh.vertexCount>INT32_MAX/(int)sizeof(Influence)) return NULL;
    if(!mesh.vertices || (!input && (!mesh.boneIndices || !mesh.boneWeights))) return NULL;
    Skin *s=MemAlloc(sizeof *s);
    if(!s) return NULL;
    *s=(Skin){0};
    int length=mesh.vertexCount*sizeof(Influence);
    s->vertices=MemAlloc(length);
    if(!s->vertices) { free_skin(s); return NULL; }
    for(int i=0;i<mesh.vertexCount;i++) {
        Influence *v=s->vertices+i;
        if(input) *v=input[i];
        else for(int k=0;k<4;k++) {
            v->id[k]=mesh.boneIndices[i*4+k];
            v->weight[k]=mesh.boneWeights[i*4+k];
        }
        if(!normalize_weights(v,count)) { free_skin(s); return NULL; }
        Vector3 p={mesh.vertices[3*i],mesh.vertices[3*i+1],mesh.vertices[3*i+2]};
        for(int k=0;k<4;k++) if(v->weight[k]>0) {
            int j=(int)v->id[k];
            extend(&s->box[j],p,!s->used[j]);
            s->used[j]=true;
            if(j>=s->count) s->count=j+1;
        }
    }
    if(!rlEnableVertexArray(mesh.vaoId)) { free_skin(s); return NULL; }
    s->buffer=rlLoadVertexBuffer(s->vertices,length,false);
    if(s->buffer) {
        rlEnableVertexBuffer(s->buffer);
        rlSetVertexAttribute(SKIN_IDS,4,RL_FLOAT,false,sizeof(Influence),0);
        rlEnableVertexAttribute(SKIN_IDS);
        rlSetVertexAttribute(SKIN_WEIGHTS,4,RL_FLOAT,false,sizeof(Influence),4*sizeof(float));
        rlEnableVertexAttribute(SKIN_WEIGHTS);
        rlDisableVertexBuffer();
    }
    rlDisableVertexArray();
    if(!s->buffer) { free_skin(s); return NULL; }
    return s;
}

static bool read_palette(Palette *out,V rows) {
    if(!w_is_array(rows)) return false;
    int n=w_as_array(rows)->size;
    if(n<1 || n>JOINTS) return false;
    out->count=n;
    for(int j=0;j<n;j++) {
        V values=w_array_get(rows,w_int(j));
        if(!w_is_array(values) || w_as_array(values)->size!=12) return false;
        for(int k=0;k<12;k++) {
            float v=w_num_to_f64(w_array_get(values,w_int(k)));
            if(!isfinite(v)) return false;
            out->joint[j].row[k]=v;
        }
    }
    return true;
}

static Vector3 deform(const Bone *bone,Vector3 p) {
    const float *v=bone->row;
    return (Vector3){v[0]*p.x+v[1]*p.y+v[2]*p.z+v[3],
                     v[4]*p.x+v[5]*p.y+v[6]*p.z+v[7],
                     v[8]*p.x+v[9]*p.y+v[10]*p.z+v[11]};
}

// The union of transformed per-joint boxes contains every convex
// combination of those points. No per-vertex readback for frustum tests.
static BoundingBox skin_bounds(const Skin *s,const Palette *p) {
    BoundingBox result={0};
    bool first=true;
    if(p->count<s->count) { w_raise(w_string("Pose is missing joints")); return result; }
    for(int i=0;i<s->count;i++) if(s->used[i]) {
        Vector3 a=s->box[i].min,b=s->box[i].max;
        for(int k=0;k<8;k++) {
            Vector3 v={k&1 ? b.x:a.x,k&2 ? b.y:a.y,k&4 ? b.z:a.z};
            extend(&result,deform(p->joint+i,v),first);
            first=false;
        }
    }
    return result;
}

static void skin_positions(const Skin *s,const Palette *p,const Mesh *mesh,float *out) {
    for(int i=0;i<mesh->vertexCount;i++) {
        Influence v=s->vertices[i];
        Vector3 src={mesh->vertices[i*3],mesh->vertices[i*3+1],mesh->vertices[i*3+2]},dst={0};
        for(int k=0;k<4;k++) if(v.weight[k]>0) {
            Vector3 q=deform(&p->joint[(int)v.id[k]],src);
            dst=Vector3Add(dst,Vector3Scale(q,v.weight[k]));
        }
        memcpy(out+3*i,&dst,3*sizeof(float));
    }
}
