// Scene-owned render surfaces. Index 0 is the planar reflection. Index 1
// carries sampleable camera depth. Two small targets ping-pong the bloom.
V w_tu_screen_shader(V handle,V id,V path) {
    const char *file=str(path);
    if(!FileExists(file)) return W_FALSE;
    return install_shader(assets(handle),slot(id),LoadShader(NULL,file));
}

// Count the RGBA16F attachment and, for the two scene views, one
// 32-bit depth surface. This excludes opaque driver bookkeeping.
static int64_t surface_bytes(RenderTexture2D t) {
    if(t.texture.format==PIXELFORMAT_UNCOMPRESSED_R8G8B8A8)
        return (int64_t)t.texture.width*t.texture.height*4;
    return (int64_t)t.texture.width*t.texture.height*(t.depth.id ? 12 :
        t.texture.format==PIXELFORMAT_UNCOMPRESSED_R32G32B32A32 ? 16 : 8);
}

static RenderTexture2D take_idle(Assets *a,int i) {
    RenderTexture2D t=a->idle[i].target;
    a->idle_bytes-=surface_bytes(t);
    a->idle_count--;
    memmove(a->idle+i,a->idle+i+1,(a->idle_count-i)*sizeof a->idle[0]);
    return t;
}

V w_tu_target_limit(V handle,V bytes) {
    Assets *a=assets(handle);
    int limit=I(bytes);
    if(limit<0) { w_raise(w_string("Invalid target budget")); return W_NIL; }
    a->idle_limit=limit;
    if(a->idle_bytes>limit) {
        unsigned int previous=rlGetActiveFramebuffer();
        while(a->idle_bytes>limit) UnloadRenderTexture(take_idle(a,0));
        rlEnableFramebuffer(previous);
    }
    return W_NIL;
}
V w_tu_target_bytes(V handle) { return w_int(assets(handle)->idle_bytes); }
V w_tu_target_hits(V handle) { return w_int(assets(handle)->target_hits); }
V w_tu_target_allocations(V handle) { return w_int(assets(handle)->target_allocations); }

static void retire_target(Assets *a,int slot,RenderTexture2D t) {
    if(!t.id) return;
    int64_t bytes=surface_bytes(t);
    if((slot>=2 && slot<=5) || bytes>a->idle_limit) {
        UnloadRenderTexture(t);
        return;
    }
    while(a->idle_bytes+bytes>a->idle_limit || a->idle_count==20)
        UnloadRenderTexture(take_idle(a,0));
    a->idle[a->idle_count].slot=slot;
    a->idle[a->idle_count++].target=t;
    a->idle_bytes+=bytes;
}

V w_tu_target(V handle,V index,V width,V height) {
    int i=I(index), w=I(width), h=I(height);
    if(i<0 || i>=TARGETS || w<1 || h<1 || w>16384 || h>16384) return W_FALSE;
    Assets *a=assets(handle);
    RenderTexture2D *t=&a->targets[i];
    if(t->texture.width==w && t->texture.height==h) return W_TRUE;
    if(i==1 || i>=4) a->resolved.output=0;
    if(i==6) a->velocity_blank=false;
    // Eviction can call rlUnloadFramebuffer, which leaves framebuffer
    // zero bound. Even a hit can evict while taking the pre-blend copy.
    unsigned int previous=rlGetActiveFramebuffer();
    for(int j=0;j<a->idle_count;j++) {
        Texture2D c=a->idle[j].target.texture;
        if(a->idle[j].slot!=i || c.width!=w || c.height!=h) continue;
        RenderTexture2D hit=take_idle(a,j);
        retire_target(a,i,*t);
        rlEnableFramebuffer(previous);
        *t=hit;
        a->target_hits++;
        return W_TRUE;
    }
    RenderTexture2D next={.id=rlLoadFramebuffer()};
    if(!next.id) return W_FALSE;
    // 17 stores four normalized diagonal transmission factors.
    int format=i==20 ? PIXELFORMAT_UNCOMPRESSED_R32G32B32A32 : i==17 ? PIXELFORMAT_UNCOMPRESSED_R8G8B8A8 : PIXELFORMAT_UNCOMPRESSED_R16G16B16A16;
    next.texture=(Texture2D){rlLoadTexture(NULL,w,h,format,1),w,h,1,format};
    SetTextureFilter(next.texture,TEXTURE_FILTER_BILINEAR);
    SetTextureWrap(next.texture,TEXTURE_WRAP_CLAMP);
    rlFramebufferAttach(next.id,next.texture.id,RL_ATTACHMENT_COLOR_CHANNEL0,RL_ATTACHMENT_TEXTURE2D,0);
    if(i<2) {
        next.depth=(Texture2D){rlLoadTextureDepth(w,h,i==0),w,h,1,19};
        rlFramebufferAttach(next.id,next.depth.id,RL_ATTACHMENT_DEPTH,
                            i==0 ? RL_ATTACHMENT_RENDERBUFFER : RL_ATTACHMENT_TEXTURE2D,0);
    }
    bool ok=next.texture.id && (i>=2 || next.depth.id) && rlFramebufferComplete(next.id);
    if(ok) {
        retire_target(a,i,*t);
        a->target_allocations++;
        *t=next;
    } else UnloadRenderTexture(next);
    rlEnableFramebuffer(previous);
    return YES(ok);
}

// Preserve the actual HDR color before blending, only when the primary
// pass contains transparency. The difference after blending incorporates
// texture alpha, additive effects, depth tests and overlapping layers.
static void capture_opaque(V handle,Assets *a) {
    Texture2D color=a->targets[1].texture;
    if(w_tu_target(handle,w_int(7),w_int(color.width),w_int(color.height))!=W_TRUE) return;
    rlDrawRenderBatchActive();
    rlActiveTextureSlot(0);
    glBindTexture(GL_TEXTURE_2D,a->targets[7].texture.id);
    glCopyTexSubImage2D(GL_TEXTURE_2D,0,0,0,0,0,color.width,color.height);
    glBindTexture(GL_TEXTURE_2D,0);
    a->has_blends=true;
}

V w_tu_target_begin(V handle,V index,V width,V height) {
    int i=I(index);
    Assets *a=assets(handle);
    if(i<0 || (i>=4 && i!=8) || !a->targets[i].id) {
        w_raise(w_string("Missing render target"));
        return W_NIL;
    }
    if(i<2) {
        Texture2D t=a->targets[i].texture;
        if(i==1) a->resolved.output=0;
        int w=I(width),h=I(height);
        a->target_aspect=(w>0 && h>0 && (int64_t)t.width*h!=(int64_t)t.height*w) ? (float)w/h : 0;
    }
    BeginTextureMode(a->targets[i]);
    // The sea needs coverage to distinguish empty sky from dark surfaces.
    ClearBackground(i==0 ? BLANK : BLACK);
    return W_NIL;
}

V w_tu_target_end(void) {
    EndTextureMode();
#ifdef __APPLE__
    if(context) BeginTextureMode(canvas);
#endif
    return W_NIL;
}

V w_tu_blit(V handle,V id,V source,V width,V height) {
    Assets *a=assets(handle);
    int i=I(source);
    Shader s=a->shaders[slot(id)];
    if(i<0 || (i>=6 && i!=8) || !a->targets[i].id || !s.id) {
        w_raise(w_string("Missing post process input"));
        return W_NIL;
    }
    Texture2D src=a->targets[i].texture;
    BeginShaderMode(s);
    SetShaderValueMatrix(s,GetShaderLocation(s,"invVP"),MatrixInvert(passVP));
    SetShaderValueMatrix(s,GetShaderLocation(s,"lightVP"),lightVP);
    SetShaderValue(s,GetShaderLocation(s,"viewPos"),&camera.position,SHADER_UNIFORM_VEC3);
    SetShaderValueTexture(s,GetShaderLocation(s,"cameraDepth"),a->targets[1].depth);
    if(I(id)==127) SetShaderValueTexture(s,GetShaderLocation(s,"glow"),a->targets[2].texture);
    if(I(id)==122 && a->targets[9].id)
        SetShaderValueTexture(s,GetShaderLocation(s,"airGrid"),a->targets[9].texture);
    if(I(id)==122 && a->indirect_air)
        SetShaderValueTexture(s,GetShaderLocation(s,"indirectAir"),a->targets[a->indirect_air].texture);
    else if(I(id)==122) {
        int unit=0;
        SetShaderValue(s,GetShaderLocation(s,"indirectAir"),&unit,SHADER_UNIFORM_INT);
    }
    SetShaderValueTexture(s,GetShaderLocation(s,"shadowMap"),shadow.texture);
    DrawTexturePro(src,(Rectangle){0,0,src.width,-src.height},
                   (Rectangle){0,0,F(width),F(height)},(Vector2){0},0,WHITE);
    EndShaderMode();
    return W_NIL;
}

// Composite on the display only, after the temporal history has been
// written. Both inputs use render UVs, even when upscaling is active.
V w_tu_flow_view(V handle,V path,V width,V height,V fraction,V gain) {
    Assets *a=assets(handle);
    if(!a->targets[6].id || !a->targets[1].id) return W_FALSE;
    if(!a->flow_view.id) {
        const char *file=str(path);
        if(!FileExists(file)) return W_FALSE;
        Shader shader=LoadShader(NULL,file);
        if(!valid_program(shader)) return W_FALSE;
        a->flow_view=shader;
    }
    Shader s=a->flow_view;
    Texture2D src=a->targets[6].texture;
    Vector3 display={F(width),F(height),F(gain)};
    float f=F(fraction);
    BeginShaderMode(s);
    SetShaderValue(s,GetShaderLocation(s,"display"),&display,SHADER_UNIFORM_VEC3);
    SetShaderValueTexture(s,GetShaderLocation(s,"surface"),a->targets[1].texture);
    DrawTexturePro(src,(Rectangle){0,0,src.width*f,-src.height},
                   (Rectangle){0,0,display.x*f,display.y},(Vector2){0},0,WHITE);
    EndShaderMode();
    return W_TRUE;
}

// Integer magnification of one camera rectangle. Sample texels directly
// so the comparison neither smooths edges nor changes sampler state.
V w_tu_loupe(V handle,V path,V index,V sx,V sy,V width,V height,V x,V y,V zoom,V outW,V outH) {
    Assets *a=assets(handle);
    int i=I(index);
    if((i!=0 && i!=1 && i!=4 && i!=5) || !a->targets[i].id) return W_FALSE;
    if(!a->loupe.id) {
        const char *file=str(path);
        if(!FileExists(file)) return W_FALSE;
        Shader shader=LoadShader(NULL,file);
        if(!valid_program(shader)) return W_FALSE;
        a->loupe=shader;
    }
    Texture2D src=a->targets[i].texture;
    // The user selects a rectangle in display pixels even during an
    // adaptive scale change. Use the actual rounded raster dimensions.
    if(I(outW)<1 || I(outH)<1) return W_FALSE;
    float dx=src.width/F(outW), dy=src.height/F(outH);
    Rectangle crop={F(sx)*dx,src.height-(F(sy)+F(height))*dy,F(width)*dx,-F(height)*dy};
    Rectangle dest={F(x),F(y),F(width)*F(zoom),F(height)*F(zoom)};
    BeginShaderMode(a->loupe);
    int mirror=i==0;
    SetShaderValue(a->loupe,GetShaderLocation(a->loupe,"mirror"),&mirror,SHADER_UNIFORM_INT);
    DrawTexturePro(src,crop,dest,(Vector2){0},0,WHITE);
    EndShaderMode();
    return W_TRUE;
}

V w_tu_temporal_shader(V handle,V path,V scaled) {
    Assets *a=assets(handle);
    Shader *dest=scaled==W_TRUE ? &a->upscale : &a->temporal;
    if(dest->id) return W_TRUE;
    const char *file=str(path);
    if(!FileExists(file)) return W_FALSE;
    Shader s={0};
    if(scaled==W_TRUE) {
        char *source=LoadFileText(file);
        if(!source) return W_FALSE;
        char *variant=TextReplaceAlloc(source,"#version 330","#version 330\n#define TU_UPSCALE");
        UnloadFileText(source);
        if(!variant) return W_FALSE;
        s=LoadShaderFromMemory(NULL,variant);
        MemFree(variant);
    } else s=LoadShader(NULL,file);
    if(!IsShaderValid(s) || s.id==rlGetShaderIdDefault()) return W_FALSE;
    *dest=s;
    return W_TRUE;
}

V w_tu_jitter(V handle,V x,V y) {
    assets(handle)->jitter=(Vector2){F(x),F(y)};
    return W_NIL;
}

// Raw diagnostics before tonemapping. Include off-camera sun texels and
// the complete half-float reflection, camera or motion attachment.
V w_tu_view_snapshot(V handle,V index) {
    int i=I(index);
    if(i!=-1 && i!=0 && i!=1 && i!=4 && i!=5 && i!=6) return W_NIL;
    RenderTexture2D t=i<0 ? shadow : assets(handle)->targets[i];
    if(!t.id) return W_NIL;
    int width=t.texture.width,height=t.texture.height;
    V bytes=w_bytes_new((int64_t)width*height*4*(i<0 ? 1 : 2));
    unsigned int restore=rlGetActiveFramebuffer();
    rlEnableFramebuffer(t.id);
    glReadPixels(0,0,width,height,GL_RGBA,i<0 ? GL_UNSIGNED_BYTE : GL_HALF_FLOAT,w_as_array(bytes)->slots);
    rlEnableFramebuffer(restore);
    return bytes;
}

// Diagnostic readback, signed movement in display pixels, positive down.
V w_tu_flow(V handle,V x,V y,V width,V height) {
    RenderTexture2D target=assets(handle)->targets[6];
    int w=target.texture.width,h=target.texture.height;
    int outW=I(width),outH=I(height);
    if(!target.id || I(x)<0 || I(y)<0 || I(x)>=outW || I(y)>=outH) return W_NIL;
    int ix=(int)((I(x)+.5)*w/outW);
    int iy=(int)((I(y)+.5)*h/outH);
    unsigned int restore=rlGetActiveFramebuffer();
    rlEnableFramebuffer(target.id);
    float f[4]={0};
    glReadPixels(ix,h-1-iy,1,1,GL_RGBA,GL_FLOAT,f);
    rlEnableFramebuffer(restore);
    if(f[3]<.5f) return W_NIL;
    V result=w_array_new_empty();
    w_array_push(result,w_float(-f[0]*outW));
    w_array_push(result,w_float(f[1]*outH));
    w_array_push(result,w_float(f[2]));
    return result;
}

static void resolve_frame(Assets *a,Shader s,float fraction,int preview) {
    TemporalFrame *frame=&a->resolved;
    int i=frame->output,input=frame->input;
    Texture2D src=a->targets[input].texture,output=a->targets[i].texture;
    rlDisableColorBlend();
    BeginShaderMode(s);
    SetShaderValue(s,GetShaderLocation(s,"showHistory"),&preview,SHADER_UNIFORM_INT);
    SetShaderValueMatrix(s,GetShaderLocation(s,"invVP"),frame->inverse);
    SetShaderValueMatrix(s,GetShaderLocation(s,"lastVP"),frame->last);
    SetShaderValue(s,GetShaderLocation(s,"eyeZ"),&frame->eye,SHADER_UNIFORM_VEC4);
    SetShaderValue(s,GetShaderLocation(s,"lastZ"),&frame->last_eye,SHADER_UNIFORM_VEC4);
    SetShaderValue(s,GetShaderLocation(s,"feedback"),&frame->feedback,SHADER_UNIFORM_FLOAT);
    SetShaderValueTexture(s,GetShaderLocation(s,"cameraDepth"),a->targets[1].depth);
    SetShaderValueTexture(s,GetShaderLocation(s,"history"),a->targets[9-i].texture);
    int motion=frame->motion,reactive=frame->reactive;
    SetShaderValue(s,GetShaderLocation(s,"reconstruct"),&frame->rebuild,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"jitter"),&frame->jitter,SHADER_UNIFORM_VEC2);
    // Match the opaque copy with the surface it came from. For
    // deferred layers both the copy and the composite include fog.
    // Reserve a separate unit only if the four rlgl samplers are full.
    int sceneUnit=reactive && input!=1 && !frame->layered ? 8 : 0;
    SetShaderValue(s,GetShaderLocation(s,"sceneColor"),&sceneUnit,SHADER_UNIFORM_INT);
    if(sceneUnit) {
        rlActiveTextureSlot(sceneUnit);
        rlEnableTexture(a->targets[1].texture.id);
        rlActiveTextureSlot(0);
    }
    SetShaderValue(s,GetShaderLocation(s,"useReactive"),&reactive,SHADER_UNIFORM_INT);
    // Unused samplers can still point to the previous mode's texture
    // units. Keep them on the bound source when those units are idle.
    int sourceUnit=0;
    if(reactive) SetShaderValueTexture(s,GetShaderLocation(s,"opaqueColor"),a->targets[7].texture);
    else SetShaderValue(s,GetShaderLocation(s,"opaqueColor"),&sourceUnit,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"motionMode"),&motion,SHADER_UNIFORM_INT);
    if(motion>0) SetShaderValueTexture(s,GetShaderLocation(s,"velocity"),a->targets[6].texture);
    else SetShaderValue(s,GetShaderLocation(s,"velocity"),&sourceUnit,SHADER_UNIFORM_INT);
    Rectangle rect={0,0,output.width*fraction,output.height};
    DrawTexturePro(src,(Rectangle){0,0,src.width*fraction,-src.height},rect,(Vector2){0},0,WHITE);
    EndShaderMode();
    if(sceneUnit) {
        rlActiveTextureSlot(sceneUnit);
        rlDisableTexture();
        rlActiveTextureSlot(0);
    }
    rlEnableColorBlend();
}

// Resolve before bloom. Alpha stores positive eye-space depth.
V w_tu_temporal(V handle,V writeIndex,V weight,V mode,V source,V reconstruct) {
    Assets *a=assets(handle);
    int i=I(writeIndex),input=I(source),motion=I(mode);
    if((i!=4 && i!=5) || !a->targets[4].id || !a->targets[5].id ||
       (input!=1 && input!=8) || !a->targets[input].id) {
        w_raise(w_string("Missing temporal surfaces"));
        return W_NIL;
    }
    Texture2D src=a->targets[input].texture,output=a->targets[i].texture;
    bool scaled=src.width!=output.width || src.height!=output.height;
    Shader s=scaled ? a->upscale : a->temporal;
    if(!s.id || (scaled && motion<0)) {
        w_raise(w_string("Missing temporal program for target dimensions"));
        return W_NIL;
    }
    // Native 4 requests one aligned tap. Compare the full stable camera
    // transforms, including projection, before permitting that shortcut.
    int rebuild=I(reconstruct);
    if(rebuild==4 && (scaled || memcmp(&a->stableVP,&a->previousVP,sizeof(Matrix)) ||
                     memcmp(&a->eyeDepth,&a->previousDepth,sizeof(Vector4)))) rebuild=3;
    a->resolved=(TemporalFrame){
        .output=i,.input=input,.motion=motion==1 && a->velocity_blank ? 0 : motion,.rebuild=rebuild,
        .reactive=motion>0 && a->has_blends,.layered=a->air_layers,.feedback=F(weight),
        .inverse=MatrixInvert(a->stableVP),.last=a->previousVP,.eye=a->eyeDepth,
        .last_eye=a->previousDepth,.jitter=a->rasterJitter
    };
    BeginTextureMode(a->targets[i]);
    resolve_frame(a,s,1,0);
    a->previousVP=a->stableVP;
    a->previousDepth=a->eyeDepth;
    return w_tu_target_end();
}

V w_tu_history_view(V handle,V fraction) {
    Assets *a=assets(handle);
    TemporalFrame f=a->resolved;
    float width=F(fraction);
    if(!f.output || f.motion<0 || f.motion>1 || !(width>0 && width<=1)) return W_FALSE;
    Texture2D src=a->targets[f.input].texture,output=a->targets[f.output].texture;
    Shader s=src.width!=output.width || src.height!=output.height ? a->upscale : a->temporal;
    if(GetShaderLocation(s,"showHistory")<0) return W_FALSE;
    resolve_frame(a,s,width,1);
    return W_TRUE;
}
