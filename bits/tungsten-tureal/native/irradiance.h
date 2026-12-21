// RGBA16F 2D atlases keep the lighting passes within the OpenGL 3.3
// device interface. Each slice has its own viewport. All color outputs
// share that viewport and are written together in one fragment invocation.

static void release_regions(Volume *v) {
    for(int i=0;i<REGION_SLOTS;i++) {
        RegionSlot *slot=&v->regions[i];
        if(slot->ring.id) UnloadRenderTexture(slot->ring);
        if(slot->normal.id) UnloadTexture(slot->normal);
        if(slot->emission.id) UnloadTexture(slot->emission);
        if(slot->paths.id) UnloadRenderTexture(slot->paths);
        *slot=(RegionSlot){0};
    }
}

V w_tu_release_regions(V handle) {
    release_regions(&assets(handle)->volume);
    return W_NIL;
}

static void release_volume(Volume *v) {
    release_regions(v);
    MemFree(v->views);
    if(v->surfaces.id) UnloadRenderTexture(v->surfaces);
    if(v->prior_paths.id) UnloadRenderTexture(v->prior_paths);
    if(v->spare.id) UnloadRenderTexture(v->spare);
    if(v->spare_normal.id) UnloadTexture(v->spare_normal);
    if(v->spare_emission.id) UnloadTexture(v->spare_emission);
    if(v->scroll.id) UnloadShader(v->scroll);
    if(v->viewer.id) UnloadShader(v->viewer);
    if(v->radiance.id) UnloadRenderTexture(v->radiance);
    if(v->probes.id) UnloadRenderTexture(v->probes);
    if(v->paths.id) UnloadRenderTexture(v->paths);
    if(v->normal.id) UnloadTexture(v->normal);
    if(v->emission.id) UnloadTexture(v->emission);
    if(v->green.id) UnloadTexture(v->green);
    if(v->blue.id) UnloadTexture(v->blue);
    *v=(Volume){0};
}

static bool volume_target(RenderTexture2D *t,Texture2D *second,Texture2D *third,int size,bool depth) {
    int w=COLUMNS*size, h=(size==VOXELS ? SLICES : SLICES/2)/COLUMNS*size;
    t->id=rlLoadFramebuffer();
    if(!t->id) return false;
    Texture2D *planes[]={&t->texture,second,third};
    int fmt=PIXELFORMAT_UNCOMPRESSED_R16G16B16A16;
    for(int i=0;i<(second ? 3 : 1);i++) {
        Texture2D *p=planes[i];
        *p=(Texture2D){rlLoadTexture(NULL,w,h,fmt,1),w,h,1,fmt};
        if(!p->id) return false;
        SetTextureFilter(*p,size==VOXELS ? TEXTURE_FILTER_POINT : TEXTURE_FILTER_BILINEAR);
        SetTextureWrap(*p,TEXTURE_WRAP_CLAMP);
        rlFramebufferAttach(t->id,p->id,RL_ATTACHMENT_COLOR_CHANNEL0+i,RL_ATTACHMENT_TEXTURE2D,0);
    }
    if(depth) {
        t->depth=(Texture2D){rlLoadTextureDepth(w,h,true),w,h,1,19};
        if(!t->depth.id) return false;
        rlFramebufferAttach(t->id,t->depth.id,RL_ATTACHMENT_DEPTH,RL_ATTACHMENT_RENDERBUFFER,0);
    }
    return rlFramebufferComplete(t->id);
}

V w_tu_volume(V handle) {
    Volume *v=&assets(handle)->volume;
    if(v->surfaces.id) return W_TRUE;
    unsigned int previous=rlGetActiveFramebuffer();
    bool ok=volume_target(&v->surfaces,&v->normal,&v->emission,VOXELS,true) &&
            volume_target(&v->radiance,NULL,NULL,VOXELS,false) &&
            volume_target(&v->probes,&v->green,&v->blue,VOXELS/2,false);
    if(!ok) release_volume(v);
    rlEnableFramebuffer(previous);
    return YES(ok);
}

V w_tu_volume_region(V handle,V x,V y,V z,V pitch,V gain) {
    Volume *v=&assets(handle)->volume;
    v->region=(Vector4){F(x),F(y),F(z),F(pitch)};
    v->gain=F(gain);
    return W_NIL;
}

V w_tu_visibility(V handle,V enabled,V cells) {
    Volume *v=&assets(handle)->volume;
    v->extended=enabled==W_TRUE;
    v->cell_visibility=cells==W_TRUE;
    return W_NIL;
}

static void bind_volume(Volume *v,Shader s) {
    int location=GetShaderLocation(s,"volume");
    if(location<0) return;
    SetShaderValue(s,location,&v->region,SHADER_UNIFORM_VEC4);
    int extended=v->extended, cells=v->cell_visibility, unit=8;
    SetShaderValue(s,GetShaderLocation(s,"extended"),&extended,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"resolveCells"),&cells,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"occupancy"),&unit,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"bounceGain"),&v->gain,SHADER_UNIFORM_FLOAT);
    SetShaderValue(s,GetShaderLocation(s,"captureSide"),&v->slice,SHADER_UNIFORM_FLOAT);
    int red=v->gain>0 ? 11 : 0, green=v->gain>0 ? 14 : 0, blue=v->gain>0 ? 15 : 0;
    SetShaderValue(s,GetShaderLocation(s,"probeR"),&red,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"probeG"),&green,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"probeB"),&blue,SHADER_UNIFORM_INT);
}

// Keep the original attachments intact if allocation fails. Depth is
// transient: every recaptured strip clears it before its first draw.
V w_tu_scroll(V handle,V path) {
    Volume *v=&assets(handle)->volume;
    if(!v->scroll.id) {
        Shader s=LoadShader(NULL,str(path));
        if(!IsShaderValid(s) || s.id==rlGetShaderIdDefault()) return W_FALSE;
        v->scroll=s;
    }
    if(!v->spare.id) {
        unsigned int previous=rlGetActiveFramebuffer();
        RenderTexture2D target={0};
        Texture2D normal={0}, emission={0};
        bool ok=volume_target(&target,&normal,&emission,VOXELS,true);
        rlEnableFramebuffer(previous);
        if(!ok) {
            if(target.id) UnloadRenderTexture(target);
            if(normal.id) UnloadTexture(normal);
            if(emission.id) UnloadTexture(emission);
            return W_FALSE;
        }
        v->spare=target;
        v->spare_normal=normal;
        v->spare_emission=emission;
    }
    return W_TRUE;
}

static void unwrap_surfaces(Volume *v) {
    int delta[2]={v->offset_x,v->offset_z};
    Shader s=v->scroll;
    RenderTexture2D old=v->spare;
    Texture2D normal=v->spare_normal, emission=v->spare_emission;
    int w=old.texture.width, h=old.texture.height;
    BeginTextureMode(v->surfaces);
    rlActiveDrawBuffers(3);
    rlDisableColorBlend();
    BeginShaderMode(s);
    SetShaderValueTexture(s,GetShaderLocation(s,"geometry"),normal);
    SetShaderValueTexture(s,GetShaderLocation(s,"emission"),emission);
    SetShaderValue(s,GetShaderLocation(s,"shift"),delta,SHADER_UNIFORM_IVEC2);
    DrawTexturePro(old.texture,(Rectangle){0,0,w,-h},(Rectangle){0,0,w,h},(Vector2){0},0,WHITE);
    EndShaderMode();
    rlEnableColorBlend();
    w_tu_target_end();
}

// Trade ownership of whole framebuffers. On a miss the next capture can
// reuse an expired slot or allocate a fresh ring through w_tu_scroll.
// Only the logical atlas is shared. Unwrap it again on a return visit.
V w_tu_exchange_region(V handle,V index,V restore,V ox,V oz) {
    Volume *v=&assets(handle)->volume;
    int i=I(index);
    if(i<0 || i>=REGION_SLOTS) return W_FALSE;
    RegionSlot incoming=v->regions[i];
    if(restore==W_TRUE && (!incoming.ring.id || !v->scroll.id)) return W_FALSE;
    v->regions[i]=(RegionSlot){v->spare,v->paths,v->spare_normal,v->spare_emission};
    v->spare=incoming.ring;
    v->paths=incoming.paths;
    v->spare_normal=incoming.normal;
    v->spare_emission=incoming.emission;
    if(restore==W_TRUE) {
        v->offset_x=I(ox);
        v->offset_z=I(oz);
        unwrap_surfaces(v);
    }
    return W_TRUE;
}

V w_tu_specialized(V handle) {
    return w_int(assets(handle)->volume.specialized);
}

V w_tu_slices(V handle,V instancing,V partial,V fixed,V ox,V oz,V cull,V group,V specialize,V clear) {
    Assets *a=assets(handle);
    start_pass(a,instancing);
    a->recording=true;
    BeginTextureMode(fixed==W_TRUE ? a->volume.spare : a->volume.surfaces);
    rlActiveDrawBuffers(3);
    if(clear==W_TRUE) ClearBackground(BLANK);
    BeginMode3D((Camera3D){{0,1,0},{0,0,0},{0,0,1},1,CAMERA_ORTHOGRAPHIC});
    rlSetMatrixModelview(MatrixIdentity());
    lighting_maps(a);
    rlDisableColorBlend();
    a->volume.anchored=fixed==W_TRUE;
    a->volume.cell_culling=cull==W_TRUE;
    Volume *v=&a->volume;
    if(group==W_TRUE && !v->views) v->views=MemAlloc(MAX_VIEWS*sizeof(SurfaceView));
    v->grouped=group==W_TRUE && v->views;
    v->view_count=0;
    v->material_binds=0;
    v->specialize=specialize==W_TRUE;
    v->specialized=0;
    a->volume.offset_x=I(ox);
    a->volume.offset_z=I(oz);
    if(partial==W_TRUE || fixed==W_TRUE) rlEnableScissorTest();
    a->volume.partial=partial==W_TRUE;
    return W_NIL;
}

// Keep each world cell at the same viewport position and use the exact
// same projection for its page across moves, including depth ties.
static V slice_piece(Assets *a,int i,int x,int y,int w,int h,int ox,int oz) {
    Volume *v=&a->volume;
    Vector4 box=v->region;
    if(v->anchored) {
        // Recover the page index before scaling so non-binary pitches
        // cannot round a shared page origin differently after a slide.
        box.x=(roundf(box.x/box.w)-ox)*box.w;
        box.z=(roundf(box.z/box.w)-oz)*box.w;
    }
    int u=i%COLUMNS*VOXELS, t=i/COLUMNS*VOXELS;
    if(!v->grouped) rlViewport(u,t,VOXELS,VOXELS);
    // The strip planner emits disjoint rectangles. In grouped mode all
    // clears precede the draws, including at both seams of the ring.
    bool clear=v->partial && v->slice>0;
    if(clear || (!v->grouped && (v->partial || v->anchored))) rlScissor(u+x,t+y,w,h);
    if(clear) ClearBackground(BLANK);
    // Two oblique projections give vertical faces a footprint. Shear
    // around the layer midpoint so the displacement stays under a texel.
    float s=2.f/(VOXELS*box.w), mid=box.y+(i+.5f)*box.w;
    passVP=(Matrix){.m0=s,.m4=s*v->slice,.m12=-1.f-s*(box.x+mid*v->slice),
                    .m5=s,.m9=s,.m13=-1.f-s*(box.z+mid),
                    .m6=-2.f/box.w,.m14=2.f*mid/box.w,.m15=1.f};
    Matrix projection=passVP;
    if(!v->grouped) rlSetMatrixProjection(passVP);
    if(w<VOXELS || h<VOXELS) {
        // Crop only the CPU visibility test. Keep the original GPU
        // projection, derivatives and rasterization at the scissor edge.
        float sx=(float)VOXELS/w, sy=(float)VOXELS/h;
        passVP.m0*=sx;
        passVP.m4*=sx;
        passVP.m12=passVP.m12*sx+(float)(VOXELS-2*x-w)/w;
        passVP.m5*=sy;
        passVP.m9*=sy;
        passVP.m13=passVP.m13*sy+(float)(VOXELS-2*y-h)/h;
    }
    // A cell floor can lie exactly on a slice plane. Allow for rounding
    // when converting its bounds to center and half-extent in clip space.
    passVP.m15+=.001f;
    if(v->grouped) {
        if(v->view_count==MAX_VIEWS) { w_raise(w_string("Too many surface views")); return W_NIL; }
        v->views[v->view_count++]=(SurfaceView){projection,passVP,u,t,x,y,w,h,(int)v->slice};
        return w_int(0);
    }
    return replay_draws(a);
}

V w_tu_slice(V handle,V index,V side,V left,V bottom,V right,V top) {
    Assets *a=assets(handle);
    Volume *v=&a->volume;
    int i=I(index),x=I(left),z=I(bottom),end_x=I(right),end_z=I(top);
    if(i<0 || i>=SLICES || v->region.w<=0 || abs(I(side))!=1 ||
       x<0 || z<0 || x>=end_x || z>=end_z || end_x>VOXELS || end_z>VOXELS) {
        w_raise(w_string("Invalid voxel slice")); return W_NIL;
    }
    v->slice=F(side);
    if(!v->anchored) return slice_piece(a,i,x,z,end_x-x,end_z-z,0,0);
    int64_t count=0;
    for(int oz=v->offset_z;oz>-VOXELS;oz-=VOXELS) {
        int b=z+oz>0 ? z+oz : 0;
        int t=end_z+oz<VOXELS ? end_z+oz : VOXELS;
        if(b>=t) continue;
        for(int ox=v->offset_x;ox>-VOXELS;ox-=VOXELS) {
            int l=x+ox>0 ? x+ox : 0;
            int r=end_x+ox<VOXELS ? end_x+ox : VOXELS;
            if(l<r) count+=w_as_int(slice_piece(a,i,l,b,r-l,t-b,ox,oz));
        }
    }
    return w_int(count);
}

V w_tu_slices_end(V handle,V publish) {
    Assets *a=assets(handle);
    end_surface_draw(a);
    a->slice_view=NULL;
    a->recording=false;
    Volume *v=&a->volume;
    v->slice=0;
    if(v->partial || v->anchored) rlDisableScissorTest();
    unbind_lighting();
    rlEnableColorBlend();
    w_tu_finish(handle,W_TRUE);
    // A staged ring still has unwritten layers. Keep the active logical
    // atlas available to the scene and inspector until the final trace.
    if(v->anchored && publish==W_TRUE) unwrap_surfaces(v);
    return w_int(v->material_binds);
}

// RG32F keeps the flattened voxel address and weight lossless. Raylib
// has no two-channel float format so allocate that attachment directly.
static bool path_target(RenderTexture2D *target,bool extended) {
    int w=288*8, h=96*(extended ? 8 : 4);
    if(target->id && target->texture.height==h) return true;
    unsigned int previous=rlGetActiveFramebuffer();
    RenderTexture2D next={.id=rlLoadFramebuffer()};
    if(!next.id) return false;
    GLuint tex=0;
    glGenTextures(1,&tex);
    glBindTexture(GL_TEXTURE_2D,tex);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RG32F,w,h,0,GL_RG,GL_FLOAT,NULL);
    glBindTexture(GL_TEXTURE_2D,0);
    next.texture=(Texture2D){tex,w,h,1,0};
    rlFramebufferAttach(next.id,tex,RL_ATTACHMENT_COLOR_CHANNEL0,RL_ATTACHMENT_TEXTURE2D,0);
    bool ok=tex && rlFramebufferComplete(next.id);
    if(ok) {
        if(target->id) UnloadRenderTexture(*target);
        *target=next;
    } else UnloadRenderTexture(next);
    rlEnableFramebuffer(previous);
    return ok;
}

// One batch of non-overlapping quads. trace.fs addresses probes with
// gl_FragCoord, so uncovered texels retain their old first-hit records.
static void trace_rectangles(Texture2D source,int height,const unsigned char *rects) {
    rlSetTexture(source.id);
    rlBegin(RL_QUADS);
    rlColor4ub(255,255,255,255);
    for(int i=0;i<8*(height/96);i++) {
        for(int layer=0;layer<12;layer++,rects+=4) {
            if(rects[0]==rects[2] || rects[1]==rects[3]) continue;
            int x=288*(i%8)+48*(layer%6);
            int y=height-96*(i/8)-48*(layer/6);
            rlVertex2i(x+rects[0],y-rects[3]);
            rlVertex2i(x+rects[0],y-rects[1]);
            rlVertex2i(x+rects[2],y-rects[1]);
            rlVertex2i(x+rects[2],y-rects[3]);
        }
    }
    rlEnd();
    rlSetTexture(0);
}

enum VolumeStage { DIRECT, TRACE_PATHS, SCROLL_PATHS, GATHER };
static void volume_filter(Assets *a,Shader s,RenderTexture2D target,Texture2D source,
                          enum VolumeStage stage,const unsigned char *rects) {
    BeginTextureMode(target);
    if(stage==GATHER) rlActiveDrawBuffers(3);
    rlDisableColorBlend();
    BeginShaderMode(s);
    SetShaderValueTexture(s,GetShaderLocation(s,"geometry"),a->volume.normal);
    // Sampler assignments survive the batch that supplied the textures.
    // Route inactive samplers back to the valid source on unit zero.
    if(stage==SCROLL_PATHS || stage==TRACE_PATHS) {
        int loc=GetShaderLocation(s,"priorPaths");
        if(stage==SCROLL_PATHS) SetShaderValueTexture(s,loc,a->volume.prior_paths.texture);
        else SetShaderValue(s,loc,&(int){0},SHADER_UNIFORM_INT);
    }
    if(stage==GATHER) {
        int loc=GetShaderLocation(s,"paths");
        if(a->volume.reuse_paths) SetShaderValueTexture(s,loc,a->volume.paths.texture);
        else SetShaderValue(s,loc,&(int){0},SHADER_UNIFORM_INT);
    }
    if(stage==DIRECT) {
        SetShaderValueTexture(s,GetShaderLocation(s,"emission"),a->volume.emission);
        SetShaderValueTexture(s,GetShaderLocation(s,"shadowMap"),shadow.texture);
        lighting_maps(a);
    }
    if(rects) trace_rectangles(source,target.texture.height,rects);
    else DrawTexturePro(source,(Rectangle){0,0,source.width,-source.height},
                        (Rectangle){0,0,target.texture.width,target.texture.height},(Vector2){0},0,WHITE);
    EndShaderMode();
    if(stage==DIRECT) unbind_lighting();
    rlEnableColorBlend();
    w_tu_target_end();
}

// Rebase cached hits and trace exposed strips in a single dispatch.
// The old target remains read-only until all probes have been resolved.
V w_tu_scroll_paths(V handle,V dx,V dz,V retained) {
    Assets *a=assets(handle);
    Volume *v=&a->volume;
    Shader s=a->shaders[123];
    int rays=v->extended ? 64 : 32;
    int delta[2]={I(dx),I(dz)}, limits[64*4];
    if(!v->paths.id || v->paths.texture.height!=rays*12 || !w_is_bytes(retained) ||
       w_as_array(retained)->size!=rays*4 || abs(delta[0])>=96 || abs(delta[1])>=96 ||
       delta[0]%2 || delta[1]%2) return W_FALSE;
    WArray *src=w_as_array(retained);
    const unsigned char *values=(const unsigned char *)src->slots+src->start;
    for(int i=0;i<rays*4;i++) limits[i]=values[i];
    int shift=GetShaderLocation(s,"scroll"), bounds=GetShaderLocation(s,"retained[0]");
    if(shift<0 || bounds<0 || !path_target(&v->prior_paths,v->extended)) return W_FALSE;
    RenderTexture2D dest=v->prior_paths;
    v->prior_paths=v->paths;
    v->paths=dest;
    SetShaderValue(s,shift,delta,SHADER_UNIFORM_IVEC2);
    SetShaderValueV(s,bounds,limits,SHADER_UNIFORM_IVEC4,rays);
    volume_filter(a,s,v->paths,v->surfaces.texture,SCROLL_PATHS,NULL);
    SetShaderValue(s,shift,(int[2]){0,0},SHADER_UNIFORM_IVEC2);
    return W_TRUE;
}

V w_tu_paths(V handle,V enabled,V refresh,V patches) {
    Assets *a=assets(handle);
    Volume *v=&a->volume;
    v->reuse_paths=enabled==W_TRUE;
    if(v->reuse_paths && refresh==W_TRUE) {
        const unsigned char *rects=NULL;
        if(patches!=W_NIL) {
            int rays=v->extended ? 64 : 32;
            if(!v->paths.id || v->paths.texture.height!=rays*12 ||
               !w_is_bytes(patches) || w_as_array(patches)->size!=rays*12*4) {
                w_raise(w_string("Invalid lighting path update")); return W_FALSE;
            }
            WArray *array=w_as_array(patches);
            rects=(const unsigned char *)array->slots+array->start;
            for(int k=0;k<rays*12*4;k+=4) {
                if(rects[k]>rects[k+2] || rects[k+1]>rects[k+3] || rects[k+2]>48 || rects[k+3]>48) {
                    w_raise(w_string("Invalid path rectangle")); return W_FALSE;
                }
            }
        }
        if(!path_target(&v->paths,v->extended)) { v->reuse_paths=false; return W_FALSE; }
        volume_filter(a,a->shaders[123],v->paths,v->surfaces.texture,TRACE_PATHS,rects);
    }
    return W_TRUE;
}

// An orthographic view of the live, unwrapped atlas. Draw directly into
// the caller's target. Nothing crosses back to the CPU or mutates the grid.
V w_tu_grid_view(V handle,V source,V x,V y,V width,V height,V channel,V layers,V yaw,V tilt,V span) {
    Assets *a=assets(handle);
    Volume *v=&a->volume;
    if(!v->surfaces.id || v->gain<=0 || v->slice || a->recording) return W_FALSE;
    if(!v->viewer.id) {
        if(source==W_NIL) return W_FALSE;
        char *fs=shader_source(source);
        if(!fs) return W_FALSE;
        Shader viewer=LoadShaderFromMemory(NULL,fs);
        MemFree(fs);
        if(!valid_program(viewer)) return W_FALSE;
        v->viewer=viewer;
    }
    Shader s=v->viewer;
    rlDrawRenderBatchActive();
    lighting_maps(a);
    bind_volume(v,s);
    BeginShaderMode(s);
    Vector4 lens={F(yaw),F(tilt),F(span),F(width)/F(height)};
    int mode[2]={I(channel),I(layers)};
    SetShaderValue(s,GetShaderLocation(s,"lens"),&lens,SHADER_UNIFORM_VEC4);
    SetShaderValue(s,GetShaderLocation(s,"mode"),mode,SHADER_UNIFORM_IVEC2);
    SetShaderValueTexture(s,GetShaderLocation(s,"geometry"),v->normal);
    SetShaderValueTexture(s,GetShaderLocation(s,"radiance"),v->radiance.texture);
    Texture2D grid=v->surfaces.texture;
    DrawTexturePro(grid,(Rectangle){0,0,grid.width,grid.height},
        (Rectangle){F(x),F(y),F(width),F(height)},(Vector2){0},0,WHITE);
    EndShaderMode();
    unbind_lighting();
    return W_TRUE;
}

// Diagnostic only. Compare every half-float in each surface plane,
// including off-camera cells which do not affect the current image.
V w_tu_surface_snapshot(V handle) {
    RenderTexture2D t=assets(handle)->volume.surfaces;
    if(!t.id) return W_NIL;
    int w=t.texture.width,h=t.texture.height;
    size_t bytes=(size_t)w*h*4*sizeof(uint16_t);
    V planes=w_bytes_new(bytes*3);
    unsigned int previous=rlGetActiveFramebuffer();
    rlEnableFramebuffer(t.id);
    for(int i=0;i<3;i++) {
        glReadBuffer(GL_COLOR_ATTACHMENT0+i);
        glReadPixels(0,0,w,h,GL_RGBA,GL_HALF_FLOAT,(unsigned char *)w_as_array(planes)->slots+i*bytes);
    }
    glReadBuffer(GL_COLOR_ATTACHMENT0);
    rlEnableFramebuffer(previous);
    return planes;
}

V w_tu_path_snapshot(V handle) {
    RenderTexture2D target=assets(handle)->volume.paths;
    if(!target.id) return W_NIL;
    int width=target.texture.width,height=target.texture.height;
    V bytes=w_bytes_new(width*height*2*sizeof(float));
    unsigned int restore=rlGetActiveFramebuffer();
    rlEnableFramebuffer(target.id);
    glReadPixels(0,0,width,height,GL_RG,GL_FLOAT,w_as_array(bytes)->slots);
    rlEnableFramebuffer(restore);
    return bytes;
}

V w_tu_transport(V handle) {
    Assets *a=assets(handle);
    Volume *v=&a->volume;
    volume_filter(a,a->shaders[124],v->radiance,v->surfaces.texture,DIRECT,NULL);
    volume_filter(a,a->shaders[125],v->probes,v->radiance.texture,GATHER,NULL);
    return W_NIL;
}
