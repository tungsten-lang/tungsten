// The scene owns both the raylib resources and the Metal cache. Copy a
// stream only on first use or replacement. Many static batches have
// deliberately discarded their original CPU vertices by this point.
V w_tu_metal_available(void) {
#ifdef __APPLE__
    return YES(!getenv("TUREAL_DISABLE_METAL") && tu_metal_available());
#else
    return W_FALSE;
#endif
}

V w_tu_metal_begin(V handle,V source,V time,V refract,V focus,V shadowLimit) {
#ifdef __APPLE__
    Assets *a=assets(handle);
    if(!a->hardware) {
        char *code=shader_source(source);
        if(!code) return W_FALSE;
        a->hardware=tu_metal_new(code);
        MemFree(code);
        if(!a->hardware) return W_FALSE;
    }
    TUField *field=tu_metal_start(a->hardware,F(time),I(shadowLimit));
    field->refract=refract==W_TRUE ? (focus==W_TRUE ? 3 : 1) : 0;
    return W_TRUE;
#else
    return W_FALSE;
#endif
}

V w_tu_metal_shader(V handle,V slot,V source) {
#ifdef __APPLE__
    char *code=shader_source(source);
    if(!code) return W_FALSE;
    bool ok=tu_metal_shader(assets(handle)->hardware,I(slot),code);
    MemFree(code);
    return YES(ok);
#else
    return W_FALSE;
#endif
}

V w_tu_metal_volume(V handle,V lo,V hi,V density,V albedo,V orders,V side) {
#ifdef __APPLE__
    TUField *field=tu_metal_field(assets(handle)->hardware);
    for(int i=0;i<3;i++) {
        field->lower[i]=F(w_array_get(lo,w_int(i)));
        field->upper[i]=F(w_array_get(hi,w_int(i)));
        if(!(field->upper[i]>field->lower[i])) return W_FALSE;
    }
    field->lower[3]=F(density);
    field->upper[3]=F(albedo);
    field->side=I(side);
    field->orders=I(orders);
    return YES(field->side>=8 && field->side<=96 && field->orders>=1 && field->orders<=6);
#else
    return W_FALSE;
#endif
}

V w_tu_copy_density(V values,V snapshot) {
    WArray *a=w_is_array(values) ? w_as_array(values) : NULL;
    WArray *b=w_is_array(snapshot) ? w_as_array(snapshot) : NULL;
    if(!a || a->ebits!=-32 || !b || b->ebits!=-32 || b->size!=a->size) return W_FALSE;
    const float *src=(const float *)a->slots+a->start;
    for(int i=0;i<a->size;i++) if(!(src[i]>=0 && src[i]<=65504)) return W_FALSE;
    memcpy((float *)b->slots+b->start,src,a->size*sizeof(float));
    return W_TRUE;
}

V w_tu_metal_density(V handle,V values,V n,V revision,V x,V y,V z) {
#ifdef __APPLE__
    void *ctx=assets(handle)->hardware;
    WArray *a=w_is_array(values) ? w_as_array(values) : NULL;
    int side=I(n);
    if(!ctx || side<2 || side>128 || !a || a->ebits!=-32 || a->size!=side*side*side) return W_FALSE;
    TUField *field=tu_metal_field(ctx);
    field->density[0]=F(x);
    field->density[1]=F(y);
    field->density[2]=F(z);
    field->density[3]=side;
    return YES(tu_metal_density(ctx,(const float *)a->slots+a->start,side,I(revision)));
#else
    return W_FALSE;
#endif
}

V w_tu_metal_beam(V handle,V x,V y,V z,V range,V dx,V dy,V dz,V outer,
                  V r,V g,V b,V inner,V distance,V tolerance,V resolution,V gain) {
#ifdef __APPLE__
    TUField *field=tu_metal_field(assets(handle)->hardware);
    if(field->beams>=4 || I(resolution)<32 || I(resolution)>1024) return W_FALSE;
    float cone=F(outer);
    field->beam[field->beams++]=(TUProjector){{F(x),F(y),F(z),F(range)},
        {F(dx),F(dy),F(dz),cone},{F(r),F(g),F(b),F(inner)},
        {F(distance),F(tolerance),sqrtf(1-cone*cone)/cone,I(resolution)},{F(gain)}};
    return W_TRUE;
#else
    return W_FALSE;
#endif
}

#ifdef __APPLE__
static void trace_material(void *ctx,Texture2D tex,uint64_t version) {
    if(tex.id==rlGetTextureIdDefault()) tex=(Texture2D){0};
    if(tu_metal_texture(ctx,tex.id,version)) return;
    GLint prev;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&prev);
    glBindTexture(GL_TEXTURE_2D,tex.id);
    void *pixels=MemAlloc(tex.width*tex.height*4);
    glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_UNSIGNED_BYTE,pixels);
    glBindTexture(GL_TEXTURE_2D,prev);
    tu_metal_image(ctx,tex.id,version,tex.width,tex.height,pixels);
    MemFree(pixels);
}

static bool trace_page(void *ctx,uint64_t key,PageBuffer *pool,PageSlot *page) {
    if(tu_metal_mesh(ctx,key,page->revision)) return true;
    PageVertex *out=tu_metal_allocate(ctx,key,page->revision,page->vertices,page->triangles,true);
    if(!out) return false;
    unsigned short *elements=(unsigned short *)(out+page->vertices);
    glBindBuffer(GL_COPY_READ_BUFFER,pool->vertices);
    glGetBufferSubData(GL_COPY_READ_BUFFER,page->base*36,page->vertices*36+(pool->bytes ? page->triangles*6 : 0),out);
    glBindBuffer(GL_COPY_READ_BUFFER,0);
    if(!pool->bytes) page_topology(elements);
    return true;
}

static bool trace_mesh(Assets *a,uint64_t key,uint64_t rev,Mesh m,Skin *skin,Palette *pose) {
    bool posed=pose && skin;
    if(posed) rev=++a->revision;
    if(tu_metal_mesh(a->hardware,key,rev)) return true;
    if(posed) {
        if(pose->count<skin->count) return false;
        bool mapped=!m.vertices;
        if(mapped) {
            if(!m.vboId || !m.vboId[0]) return false;
            glBindBuffer(GL_COPY_READ_BUFFER,m.vboId[0]);
            m.vertices=glMapBuffer(GL_COPY_READ_BUFFER,GL_READ_ONLY);
            if(!m.vertices) { glBindBuffer(GL_COPY_READ_BUFFER,0); return false; }
        }
        skin_positions(skin,pose,&m,position_scratch(a,m.vertexCount));
        if(mapped) {
            glUnmapBuffer(GL_COPY_READ_BUFFER);
            glBindBuffer(GL_COPY_READ_BUFFER,0);
        }
        m.vertices=a->pick_buffer;
    }
    int n=m.vertexCount;
    if(!m.indices && m.triangleCount*3>n) return false;
    PageVertex *out=tu_metal_allocate(a->hardware,key,rev,n,m.triangleCount,m.indices!=NULL);
    if(!out) return false;
    if(m.indices) memcpy(out+n,m.indices,6ul*m.triangleCount);
    const void *data[]={m.vertices,m.texcoords,m.normals,m.colors};
    const int offsets[]={0,24,12,32},sizes[]={12,8,12,4};
    for(int j=0;j<n;j++) out[j]=(PageVertex){.color=WHITE};
    for(int k=0;k<4;k++) {
        if(posed && k==2) continue; // Reconstruct deformed face normals at the hit.
        const unsigned char *p=data[k];
        if(!p && m.vboId && m.vboId[k]) {
            glBindBuffer(GL_COPY_READ_BUFFER,m.vboId[k]);
            p=glMapBuffer(GL_COPY_READ_BUFFER,GL_READ_ONLY);
        }
        if(p) for(int j=0;j<n;j++) memcpy((char *)(out+j)+offsets[k],p+j*sizes[k],sizes[k]);
        if(!data[k] && p) glUnmapBuffer(GL_COPY_READ_BUFFER);
        glBindBuffer(GL_COPY_READ_BUFFER,0);
        if(!p && !k) return false;
    }
    return true;
}
#endif

V w_tu_metal_node(V handle,V group,V id,V imported,V x,V y,V z,V scale,V angle,V palette,
                  V row,V mask,V texture,V tiling,V mode,V cutoff,V opacity,V optics,V replace,
                  V mirror,V emission,V projection,V red,V green,V blue,V choices,V level,V program,V node,V controls) {
#ifdef __APPLE__
    Assets *a=assets(handle);
    void *ctx=a->hardware;
    int i=imported==W_TRUE ? slot(id) : I(id);
    Geometry *geo=imported==W_TRUE ? &a->models[i] : NULL;
    if(!ctx || (geo ? !geo->model.meshCount : (i<0 || i>=a->count))) return W_FALSE;
    float params[4]={0};
    if(I(program)) {
        if(!w_is_array(controls) || w_as_array(controls)->size!=4) return W_FALSE;
        for(int k=0;k<4;k++) params[k]=F(w_array_get(controls,w_int(k)));
    }
    tu_metal_job(ctx,I(program),I(node),params);
    Instances *g=I(group)<0 ? NULL : instance_group(a,group);
    const unsigned char *selected=selected_levels(choices,g,level);
    Batch *b=geo ? NULL : a->batches+i;
    PageBuffer *pool=b ? b->pages : NULL;
    if(pool && (I(row)<0 || I(row)>=pool->cut_count)) return YES(!pool->cut_count);
    PageCut cut=pool ? pool->cuts[I(row)] : (PageCut){0};
    Palette pose;
    if(palette!=W_NIL && !read_palette(&pose,palette)) return W_FALSE;
    Matrix parent=transform(x,y,z,scale,angle);
    Vector3 filter=glass_filter(optics);
    if(b && !b->trace_version) b->trace_version=++a->revision;
    int count=geo ? geo->model.meshCount : pool ? cut.count : 1;
    for(int j=0;j<count;j++) {
        Mesh m=geo ? geo->model.meshes[j] : b->mesh;
        if(!pool && !m.triangleCount) continue;
        int part=pool ? pool->selection[cut.start+j] : j;
        uint64_t key=((uint64_t)(geo!=NULL)<<63)|((uint64_t)i<<32)|(unsigned)part;
        if(pool) {
            if(!trace_page(ctx,key,pool,pool->slots+part)) return W_FALSE;
        } else {
            Skin *skin=geo ? (geo->skins ? geo->skins[j] : NULL) : b->skin;
            uint64_t rev=geo ? a->model_revision[i] : b->trace_version;
            if(!trace_mesh(a,key,rev,m,skin,palette==W_NIL ? NULL : &pose)) return W_FALSE;
        }
        int alpha=I(mode);
        float threshold=F(cutoff);
        TUMaterial material={1,0,{F(red),F(green),F(blue),1},
            {F(mirror),F(emission),F(tiling),0},{filter.x,filter.y,filter.z,F(opacity)}};
        if(optics!=W_NIL) {
            material.eta=F(w_array_get(optics,w_int(3)));
            material.width=F(w_array_get(optics,w_int(4)));
        }
        Texture2D tex={0};
        uint64_t version=0;
        if(geo && replace!=W_TRUE) {
            int mat=geo->model.meshMaterial[j];
            MaterialMap base=geo->model.materials[mat].maps[MATERIAL_MAP_ALBEDO];
            tex=base.texture;
            version=((uint64_t)a->model_revision[i]<<16)|i;
            Vector4 color=ColorNormalize(base.color);
            if(geo->layers) {
                Layer l=geo->layers[mat];
                color=l.color;
                if(alpha<0) { alpha=l.mode; threshold=l.cutoff; }
            }
            material.tint[0]*=color.x;
            material.tint[1]*=color.y;
            material.tint[2]*=color.z;
            material.tint[3]=color.w;
        }
        if(I(texture)>=0) {
            int k=slot(texture);
            tex=a->textures[k][0];
            version=(1ull<<63)|((uint64_t)a->alpha_revision[k]<<16)|k;
        }
        trace_material(ctx,tex,version);
        material.surface[3]=alpha==MASK ? threshold : alpha>=BLEND ? -1 : 0;
        for(int k=0;k<(g ? g->count : 1);k++) {
            if(selected && selected[k]!=I(level)) continue;
            Matrix world=g ? instance_world(g,k,parent) : parent;
            if(geo) world=MatrixMultiply(geo->model.transform,world);
            tu_metal_instance(ctx,MatrixToFloatV(world).v,I(mask),material,I(projection));
        }
    }
    return W_TRUE;
#else
    return W_FALSE;
#endif
}

V w_tu_metal_render(V handle,V x,V y,V z,V tx,V ty,V tz,V fov,V sx,V sy,V sz,
                    V percent,V textured,V samples,V pipeline,V local,V fixed,V radii,V interactive) {
#ifdef __APPLE__
    Assets *a=assets(handle);
    int w=I(w_tu_width()),h=I(w_tu_height());
    int nx=w*I(percent)/100,ny=h*I(percent)/100;
    if(!a->hardware || nx<=0 || ny<=0 || nx>w || ny>h) return W_FALSE;
    TUCamera camera={{F(x),F(y),F(z),tanf(F(fov)*DEG2RAD*.5f)},
        {F(tx),F(ty),F(tz),(float)w/h},{F(sx),F(sy),F(sz),0},nx,ny,textured==W_TRUE,I(samples)};
    int live=I(local),count=live+a->fixed_count;
    if(live<0 || live>LIGHTS || !w_is_array(radii) || w_as_array(radii)->size!=count) return W_FALSE;
    TULamp lamps[256+LIGHTS]={0};
    if(a->fixed_count) {
        int side=(int)a->light_bounds.w;
        WArray *grid=w_is_array(fixed) ? w_as_array(fixed) : NULL;
        if(!grid || grid->ebits!=-32 || grid->size<side*side*4+12*a->fixed_count) return W_FALSE;
        const float *src=(float *)grid->slots+grid->start+side*side*4;
        for(int i=0;i<a->fixed_count;i++) memcpy(lamps+i,src+12*i,12*sizeof(float));
    }
    for(int i=0;i<live;i++) {
        TULamp *l=lamps+a->fixed_count+i;
        memcpy(l->position,a->sources+i,16);
        memcpy(l->direction,a->directions+i,16);
        memcpy(l->intensity,a->intensities+i,16);
    }
    for(int i=0;i<count;i++) lamps[i].radius[0]=F(w_array_get(radii,w_int(i)));
    camera.sun[3]=count;
    // Do not redisplay a stale queued frame when returning from a
    // different renderer or switching live display to a still.
    bool queue=pipeline==W_TRUE && a->trace_frame+1==drawing_frame;
    metal_playback=pipeline==W_TRUE && !context && (IsWindowFocused() || getenv("TUREAL_WINDOWED_CAPTURE")) &&
        !getenv("TUREAL_LEGACY_TRACE_PACING");
    rlDrawRenderBatchActive();
    const void *pixels=tu_metal_render(a->hardware,camera,lamps,queue,interactive==W_TRUE,&a->trace_stats);
    a->trace_frame=drawing_frame;
    if(!pixels) return W_FALSE;
    if(a->trace_stats.shared) return W_TRUE;
    // The completed frame can have a different scale from this request.
    nx=a->trace_stats.width;
    ny=a->trace_stats.height;
    if(a->traced.width!=nx || a->traced.height!=ny) {
        if(a->traced.id) UnloadTexture(a->traced);
        a->traced=LoadTextureFromImage((Image){(void *)pixels,nx,ny,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8});
        SetTextureFilter(a->traced,TEXTURE_FILTER_BILINEAR);
    } else if(a->trace_stats.reused!=2) UpdateTexture(a->traced,pixels);
    DrawTexturePro(a->traced,(Rectangle){0,0,nx,ny},(Rectangle){0,0,w,h},(Vector2){0},0,WHITE);
    return W_TRUE;
#else
    return W_FALSE;
#endif
}

V w_tu_metal_stats(V handle) {
    TUTraceStats s=assets(handle)->trace_stats;
    V r=w_array_new_empty();
    int v[]={s.meshes,s.instances,s.triangles,s.builds,s.updates,s.maps};
    for(int j=0;j<6;j++) w_array_push(r,w_int(v[j]));
    w_array_push(r,w_float(s.gpu_ms));
    w_array_push(r,w_float(s.wait_ms));
    w_array_push(r,w_int(s.deformed));
    w_array_push(r,w_int(s.refits));
    w_array_push(r,w_int(s.cells));
    w_array_push(r,w_int(s.photons));
    w_array_push(r,w_int(s.reused));
    w_array_push(r,w_int(s.shared));
    w_array_push(r,w_int(s.uploaded));
    w_array_push(r,w_int(s.width));
    w_array_push(r,w_int(s.height));
    w_array_push(r,w_int(s.interactive));
    w_array_push(r,w_int(s.specialized));
    w_array_push(r,w_int(s.samples));
    w_array_push(r,w_int(s.shadowCapacity));
    w_array_push(r,w_int(s.shadowCount));
    w_array_push(r,w_int(s.shadowFallback));
    return r;
}
