// World-space BVH shared verbatim by CPU queries and GLSL. Preorder nodes
// contain an escape offset and a leaf size. Neither walker needs a stack.
// Refit uses the previous triangle permutation in linear time.
typedef struct { Vector3 a,b,c; int object,instance,face; } TraceTriangle;
struct RayIndex {
    TraceTriangle *faces;
    int *order;
    Vector4 *data;
    int capacity,count,objects,root,end,previous,rows,height;
    GLuint texture;
};
enum { RAY_WIDTH=2048, RAY_LIMIT=1048576 };

static void free_rays(RayIndex *r) {
    if(!r) return;
    if(r->texture) glDeleteTextures(1,&r->texture);
    MemFree(r->faces);
    MemFree(r->data);
    MemFree(r->order);
    MemFree(r);
}
static GLuint ray_map(RayIndex *r) { return r->texture; }
static void bind_rays(RayIndex *r,Shader shader) {
    if(!r) return;
    int loc=GetShaderLocation(shader,"rayRange");
    if(loc<0) return;
    int unit=10,range[]={r->root,r->end};
    SetShaderValue(shader,GetShaderLocation(shader,"rayTree"),&unit,SHADER_UNIFORM_INT);
    SetShaderValue(shader,loc,range,SHADER_UNIFORM_IVEC2);
}
static void reserve_records(RayIndex *r,int records) {
    int rows=(records+RAY_WIDTH-1)/RAY_WIDTH;
    if(rows<=r->rows) return;
    r->data=grow_buffer(r->data,rows*RAY_WIDTH,sizeof(Vector4));
    r->rows=rows;
}
V w_tu_ray_begin(V handle,V count) {
    Assets *a=assets(handle);
    int n=I(count);
    if(n<0 || n>65536) { w_raise(w_string("Ray object limit")); return W_NIL; }
    if(!a->rays) {
        a->rays=MemAlloc(sizeof(RayIndex));
        if(a->rays) *a->rays=(RayIndex){0};
    }
    RayIndex *r=a->rays;
    if(!r) { w_raise(w_string("Cannot allocate ray index")); return W_NIL; }
    r->count=r->end=0;
    r->objects=n;
    r->root=n*2;
    reserve_records(r,r->root);
    return W_NIL;
}

static Vector4 ray_record(Vector3 p,float w) { return (Vector4){p.x,p.y,p.z,w}; }
static Vector3 ray_xyz(Vector4 p) { return (Vector3){p.x,p.y,p.z}; }
V w_tu_ray_add(V handle,V object,V group,V id,V imported,V x,V y,V z,V scale,V angle,V palette,
               V red,V green,V blue,V mirror,V glow) {
    Assets *a=assets(handle);
    RayIndex *r=a->rays;
    int index=I(object);
    if(!r || index<0 || index>=r->objects) return W_FALSE;
    Vector3 rgb=P(red,green,blue);
    r->data[index*2]=ray_record(rgb,F(mirror));
    r->data[index*2+1]=ray_record(Vector3Scale(rgb,F(glow)),0);
    Instances *g=I(group)<0 ? NULL : instance_group(a,group);
    int i=imported==W_TRUE ? slot(id) : I(id);
    Geometry *geo=imported==W_TRUE ? &a->models[i] : NULL;
    if(geo ? !geo->model.meshCount : (i<0 || i>=a->count)) return W_FALSE;
    Matrix parent=transform(x,y,z,scale,angle);
    Palette pose;
    if(palette!=W_NIL && !read_palette(&pose,palette)) return W_FALSE;
    int base=0,instances=g ? g->count : 1;
    for(int j=0;j<(geo ? geo->model.meshCount : 1);j++) {
        Mesh m=geo ? geo->model.meshes[j] : a->batches[i].mesh;
        if(!m.vertices) return W_FALSE;
        Skin *skin=geo ? (geo->skins ? geo->skins[j] : NULL) : a->batches[i].skin;
        if(skin && palette!=W_NIL) {
            if(pose.count<skin->count) return W_FALSE;
            skin_positions(skin,&pose,&m,position_scratch(a,m.vertexCount));
            m.vertices=a->pick_buffer;
        }
        if(instances && m.triangleCount>(RAY_LIMIT-r->count)/instances) {
            w_raise(w_string("Ray triangle limit")); return W_FALSE;
        }
        int needed=r->count+instances*m.triangleCount;
        if(needed>r->capacity) {
            int capacity=128;
            while(capacity<needed) capacity*=2;
            r->faces=grow_buffer(r->faces,capacity,sizeof(TraceTriangle));
            r->order=grow_buffer(r->order,capacity,sizeof(int));
            r->capacity=capacity;
        }
        for(int k=0;k<instances;k++) {
            Matrix world=g ? instance_world(g,k,parent) : parent;
            if(geo) world=MatrixMultiply(geo->model.transform,world);
            for(int f=0;f<m.triangleCount;f++) {
                Vector3 p[3];
                for(int v=0;v<3;v++) {
                    int q=m.indices ? m.indices[3*f+v] : 3*f+v;
                    if(q>=m.vertexCount) return W_FALSE;
                    memcpy(&p[v],m.vertices+3*q,sizeof(Vector3));
                    p[v]=Vector3Transform(p[v],world);
                }
                r->faces[r->count++]=(TraceTriangle){p[0],p[1],p[2],index,k,base+f};
            }
        }
        base+=m.triangleCount;
    }
    return W_TRUE;
}

static float trace_axis(Vector3 p,int axis) { return axis==0 ? p.x : axis==1 ? p.y : p.z; }
static Vector3 trace_center(TraceTriangle f) {
    return Vector3Scale(Vector3Add(f.a,Vector3Add(f.b,f.c)),1.f/3.f);
}
static int split_faces(RayIndex *r,int begin,int end) {
    Vector3 lo=trace_center(r->faces[r->order[begin]]),hi=lo;
    for(int i=begin+1;i<end;i++) {
        Vector3 p=trace_center(r->faces[r->order[i]]);
        lo=Vector3Min(lo,p);
        hi=Vector3Max(hi,p);
    }
    Vector3 span=Vector3Subtract(hi,lo);
    int axis=span.x>span.y ? 0 : 1;
    if(span.z>trace_axis(span,axis)) axis=2;
    float cut=.5f*(trace_axis(lo,axis)+trace_axis(hi,axis));
    int mid=begin;
    for(int i=begin;i<end;i++) {
        int n=r->order[i];
        if(trace_axis(trace_center(r->faces[n]),axis)<cut) {
            r->order[i]=r->order[mid];
            r->order[mid++]=n;
        }
    }
    // Bound recursion even for coincident centroids or outliers.
    int guard=(end-begin+7)/8;
    return mid<begin+guard || end-mid<guard ? (begin+end)/2 : mid;
}
static BoundingBox build_rays(RayIndex *r,int begin,int end,bool refit) {
    int at=r->end;
    r->end+=2;
    int count=end-begin;
    BoundingBox box;
    if(count<=4) {
        for(int i=begin;i<end;i++) {
            TraceTriangle t=r->faces[r->order[i]];
            extend(&box,t.a,i==begin);
            extend(&box,t.b,false);
            extend(&box,t.c,false);
            r->data[r->end++]=ray_record(t.a,t.object);
            r->data[r->end++]=ray_record(Vector3Subtract(t.b,t.a),t.instance);
            r->data[r->end++]=ray_record(Vector3Subtract(t.c,t.a),t.face);
        }
    } else {
        // Inner nodes store the negative left subtree size for refitting.
        int mid=refit ? begin-(int)r->data[at+1].w : split_faces(r,begin,end);
        box=build_rays(r,begin,mid,refit);
        BoundingBox right=build_rays(r,mid,end,refit);
        extend(&box,right.min,false);
        extend(&box,right.max,false);
        count=begin-mid;
    }
    r->data[at]=ray_record(box.min,r->end);
    r->data[at+1]=ray_record(box.max,count);
    return box;
}
V w_tu_ray_commit(V handle,V reuse) {
    RayIndex *r=assets(handle)->rays;
    if(!r || !r->count) {
        if(r) r->previous=r->end=0;
        return w_int(0);
    }
    reserve_records(r,r->root+7*r->count);
    bool refit=reuse==W_TRUE && r->previous==r->count;
    if(!refit) for(int i=0;i<r->count;i++) r->order[i]=i;
    r->end=r->root;
    build_rays(r,0,r->count,refit);
    r->previous=r->count;
    int rows=(r->end+RAY_WIDTH-1)/RAY_WIDTH;
    glActiveTexture(GL_TEXTURE0);
    if(rows>r->height) {
        GLuint image=air_image(GL_RGBA32F,RAY_WIDTH,rows,GL_RGBA,GL_FLOAT);
        if(!image) { w_raise(w_string("Cannot allocate ray texture")); return W_NIL; }
        if(r->texture) glDeleteTextures(1,&r->texture);
        r->texture=image;
        r->height=rows;
    }
    glBindTexture(GL_TEXTURE_2D,r->texture);
    glTexSubImage2D(GL_TEXTURE_2D,0,0,0,RAY_WIDTH,rows,GL_RGBA,GL_FLOAT,r->data);
    glBindTexture(GL_TEXTURE_2D,0);
    return w_int(refit ? -r->count : r->count);
}

static float trace_reciprocal(float d) { return fabsf(d)<1.e-20f ? copysignf(1.e20f,d) : 1.f/d; }
V w_tu_ray_query(V handle,V ox,V oy,V oz,V dx,V dy,V dz,V limit,V minimum,V any) {
    RayIndex *r=assets(handle)->rays;
    if(!r || !r->end) return W_NIL;
    Vector3 o=P(ox,oy,oz),d=Vector3Normalize(P(dx,dy,dz));
    Vector3 inv={trace_reciprocal(d.x),trace_reciprocal(d.y),trace_reciprocal(d.z)};
    float nearT=F(minimum),farT=F(limit),u=0,v=0;
    int hit=-1;
    for(int at=r->root;at<r->end;) {
        Vector4 a=r->data[at],b=r->data[at+1];
        Vector3 s=Vector3Multiply(Vector3Subtract(ray_xyz(a),o),inv);
        Vector3 t=Vector3Multiply(Vector3Subtract(ray_xyz(b),o),inv);
        Vector3 lo=Vector3Min(s,t),hi=Vector3Max(s,t);
        if(fmaxf(nearT,fmaxf(lo.x,fmaxf(lo.y,lo.z)))>fminf(farT,fminf(hi.x,fminf(hi.y,hi.z)))) {
            at=(int)a.w;
            continue;
        }
        at+=2;
        for(int j=0;j<(int)b.w;j++,at+=3) {
            Vector3 e=ray_xyz(r->data[at+1]),f=ray_xyz(r->data[at+2]);
            Vector3 p=Vector3CrossProduct(d,f),q=Vector3Subtract(o,ray_xyz(r->data[at]));
            float det=Vector3DotProduct(e,p);
            if(fabsf(det)<1.e-12f) continue;
            float x=Vector3DotProduct(q,p)/det;
            if(x<0 || x>1) continue;
            Vector3 k=Vector3CrossProduct(q,e);
            float y=Vector3DotProduct(d,k)/det;
            if(y<0 || x+y>1) continue;
            float z=Vector3DotProduct(f,k)/det;
            if(z<nearT || z>=farT) continue;
            if(any==W_TRUE) return W_TRUE;
            hit=at; u=x; v=y; farT=z;
        }
    }
    if(hit<0) return W_NIL;
    Vector3 point=Vector3Add(o,Vector3Scale(d,farT));
    Vector3 n=Vector3Normalize(Vector3CrossProduct(ray_xyz(r->data[hit+1]),ray_xyz(r->data[hit+2])));
    if(Vector3DotProduct(n,d)>0) n=Vector3Negate(n);
    V result=w_array_new_empty();
    for(int j=0;j<3;j++) w_array_push(result,w_int((int)r->data[hit+j].w));
    float fields[]={farT,point.x,point.y,point.z,n.x,n.y,n.z,1-u-v,u,v};
    for(int j=0;j<10;j++) w_array_push(result,w_float(fields[j]));
    return result;
}
