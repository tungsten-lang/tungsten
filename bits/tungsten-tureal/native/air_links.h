// World grid cells are centered at half a pitch. Each positive-axis
// connection stores the union of 16 sub-rays cut by any opaque triangle.
// Projecting onto all three coordinate planes catches thin and oblique
// walls, including surfaces that contain no cell centers.
enum { AIR_CELLS=64*32*64, AIR_MASK_BYTES=6*AIR_CELLS, AIR_PAD_BYTES=6*80*48*80 };

static int air_address(int x,int y,int z) {
    return (x+(y&7)*64)+512*(z+(y>>3)*64);
}

static void air_triangle(unsigned char *mask,bool padded,Vector3 a,Vector3 b,Vector3 c) {
    const int limit[3]={padded?80:64,padded?48:32,padded?80:64};
    float p[3]={a.x,a.y,a.z},q[3]={b.x,b.y,b.z},r[3]={c.x,c.y,c.z};
    for(int i=0;i<3;i++) {
        if(!isfinite(p[i]) || !isfinite(q[i]) || !isfinite(r[i])) return;
        if(fminf(p[i],fminf(q[i],r[i]))>limit[i] || fmaxf(p[i],fmaxf(q[i],r[i]))<0) return;
    }
    for(int d=0;d<3;d++) {
        int u=(d+1)%3,v=(d+2)%3;
        float ux=q[u]-p[u],uy=q[v]-p[v],vx=r[u]-p[u],vy=r[v]-p[v];
        float det=ux*vy-uy*vx;
        if(fabsf(det)<1.e-10f) continue;
        int x0=(int)floorf(4*fmaxf(0,fminf(p[u],fminf(q[u],r[u]))));
        int x1=(int)ceilf(4*fminf(limit[u],fmaxf(p[u],fmaxf(q[u],r[u]))));
        int y0=(int)floorf(4*fmaxf(0,fminf(p[v],fminf(q[v],r[v]))));
        int y1=(int)ceilf(4*fminf(limit[v],fmaxf(p[v],fmaxf(q[v],r[v]))));
        for(int y=y0;y<y1;y++) for(int x=x0;x<x1;x++) {
            float dx=(x+.5f)*.25f-p[u],dy=(y+.5f)*.25f-p[v];
            float s=(dx*vy-dy*vx)/det,t=(dy*ux-dx*uy)/det;
            if(s<-.00001f || t<-.00001f || s+t>1.00001f) continue;
            float h=p[d]+(q[d]-p[d])*s+(r[d]-p[d])*t;
            if(!(h>=.5f && h<limit[d]-.5f)) continue;
            int at[3];
            at[d]=(int)(h-.5f);
            at[u]=x>>2;
            at[v]=y>>2;
            int bit=(x&3)+4*(y&3);
            int index=padded ? at[0]+80*(at[2]+80*at[1]) : air_address(at[0],at[1],at[2]);
            int offset=6*index+d*2;
            mask[offset+(bit>>3)]|=1u<<(bit&7);
        }
    }
}

// Reuse the scene's selection scratch. No draw or hit retains this
// pointer. Skin a shared mesh once before visiting all its placements.
static float *position_scratch(Assets *a,int vertices) {
    if(vertices>a->pick_capacity) {
        a->pick_buffer=grow_buffer(a->pick_buffer,vertices,sizeof(Vector3));
        a->pick_capacity=vertices;
    }
    return a->pick_buffer;
}

V w_tu_block_air(V handle,V data,V group,V id,V imported,V x,V y,V z,V scale,V yaw,
                 V left,V bottom,V back,V pitch,V palette) {
    Assets *a=assets(handle);
    unsigned size=0;
    unsigned char *mask=tex_bytes(data,&size);
    if(!mask || (size!=AIR_MASK_BYTES && size!=AIR_PAD_BYTES) || !(F(pitch)>0)) return W_FALSE;
    bool model=imported==W_TRUE;
    int index=model ? slot(id) : I(id);
    if(!model && (index<0 || index>=a->count)) return W_FALSE;
    Geometry *geo=model ? a->models+index : NULL;
    Model m=model ? geo->model : (Model){0};
    if(model && m.meshCount<1) return W_FALSE;
    Instances *g=I(group)<0 ? NULL : instance_group(a,group);
    Matrix parent=transform(x,y,z,scale,yaw);
    Vector3 origin=P(left,bottom,back);
    float inv=1.f/F(pitch);
    Palette pose;
    if(palette!=W_NIL && !read_palette(&pose,palette)) return W_FALSE;
    for(int j=0;j<(model ? m.meshCount : 1);j++) {
        Mesh mesh=model ? m.meshes[j] : a->batches[index].mesh;
        Skin *skin=model ? (geo->skins ? geo->skins[j] : NULL) : a->batches[index].skin;
        bool skinned=skin && palette!=W_NIL;
        if(mesh.vertexCount<=0 || !mesh.vertices || (skinned && pose.count<skin->count)) return W_FALSE;
        float *points=mesh.vertices;
        if(skinned) points=position_scratch(a,mesh.vertexCount);
        if(skinned) skin_positions(skin,&pose,&mesh,points);
        for(int k=0;k<(g ? g->count : 1);k++) {
            Matrix world=g ? instance_world(g,k,parent) : parent;
            if(model) world=MatrixMultiply(m.transform,world);
            for(int f=0;f<mesh.triangleCount;f++) {
                Vector3 tri[3];
                for(int n=0;n<3;n++) {
                    int i=mesh.indices ? mesh.indices[3*f+n] : 3*f+n;
                    if(i>=mesh.vertexCount) return W_FALSE;
                    const float *v=points+3*i;
                    Vector3 p={v[0],v[1],v[2]};
                    p=Vector3Transform(p,world);
                    tri[n]=Vector3Scale(Vector3Subtract(p,origin),inv);
                }
                air_triangle(mask,size==AIR_PAD_BYTES,tri[0],tri[1],tri[2]);
            }
        }
    }
    return W_TRUE;
}

// Select a window in a fixed world lattice. Keep eight spare cells on
// every side so small movements never rasterize the static mesh again.
V w_tu_air_window(V source,V destination,V x,V y,V z) {
    unsigned n=0,m=0;
    const unsigned char *base=tex_bytes(source,&n);
    unsigned char *out=tex_bytes(destination,&m);
    int ox=I(x),oy=I(y),oz=I(z);
    if(!base || !out || m!=AIR_MASK_BYTES || ox<0 || oy<0 || oz<0 ||
       ox>16 || oy>16 || oz>16) return W_FALSE;
    if(n==AIR_MASK_BYTES) {
        if(ox || oy || oz) return W_FALSE;
        memcpy(out,base,n);
        return W_TRUE;
    }
    if(n!=AIR_PAD_BYTES) return W_FALSE;
    for(int j=0;j<32;j++) for(int k=0;k<64;k++) {
        const unsigned char *row=base+6*(ox+80*(k+oz+80*(j+oy)));
        unsigned char *p=out+6*air_address(0,j,k);
        memcpy(p,row,6*64);
        // The final face on each axis has no neighbor in this window.
        p[6*63]=p[6*63+1]=0;
        if(j==31) for(int i=0;i<64;i++) p[6*i+2]=p[6*i+3]=0;
        if(k==63) for(int i=0;i<64;i++) p[6*i+4]=p[6*i+5]=0;
    }
    return W_TRUE;
}

// Keep the texture and packed pixels in the scene. Compare contiguous
// atlas rows before packing and submit only the affected vertical span.
// A pose change inside the same sub-ray footprint costs no GPU work.
V w_tu_publish_air(V handle,V data,V previous,V x,V y,V z,V pitch,V gpu) {
    Assets *a=assets(handle);
    unsigned size=0,old_size=0;
    const unsigned char *mask=tex_bytes(data,&size);
    const unsigned char *old=previous==W_NIL ? NULL : tex_bytes(previous,&old_size);
    if(!mask || size!=AIR_MASK_BYTES || (old && old_size!=size)) return w_int(-1);
    // A full-screen GPU resolve overwrites every pixel. Avoid packing
    // and uploading a second copy of the same static coverage. Returning
    // to the CPU path explicitly republishes all rows.
    if(gpu!=W_TRUE) a->coverage.colored=false;
    if(gpu==W_TRUE && a->air_links.id) {
        a->air_region=(Vector4){F(x),F(y),F(z),F(pitch)};
        return w_int(-2);
    }
    if(!a->air_pixels) a->air_pixels=MemAlloc(4*AIR_CELLS);
    unsigned char *pixels=a->air_pixels;
    if(!pixels) return w_int(-1);
    bool full=!a->air_links.id || !old;
    int blocked=full ? 0 : a->air_blocked,lo=256,hi=-1;
    for(int row=0;row<256;row++) {
        int first=row*512;
        if(!full && !memcmp(mask+6*first,old+6*first,512*6)) continue;
        for(int i=first;i<first+512;i++) {
            for(int d=0;d<3;d++) {
                int offset=i*6+2*d;
                unsigned bits=mask[offset]|(mask[offset+1]<<8);
                unsigned char v=((16-__builtin_popcount(bits))*255+8)/16;
                if(!full && pixels[i*4+d]==v) continue;
                if(!full) blocked-=pixels[i*4+d]<255;
                pixels[i*4+d]=v;
                blocked+=v<255;
                if(row<lo) lo=row;
                hi=row;
            }
            pixels[i*4+3]=255;
        }
    }
    Vector4 region={F(x),F(y),F(z),F(pitch)};
    if(!a->air_links.id) {
        Image image={pixels,512,256,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8};
        a->air_links=LoadTextureFromImage(image);
        if(!IsTextureValid(a->air_links)) return w_int(-1);
    } else if(hi>=lo) {
        rlDrawRenderBatchActive();
        UpdateTextureRec(a->air_links,(Rectangle){0,lo,512,hi-lo+1},pixels+4*512*lo);
    } else if(!memcmp(&region,&a->air_region,sizeof region)) return w_int(-2);
    a->air_region=region;
    if(full || hi>=lo) a->diagonal_dirty=true;
    a->air_blocked=blocked;
    a->world_field=0;
    return w_int(blocked);
}
