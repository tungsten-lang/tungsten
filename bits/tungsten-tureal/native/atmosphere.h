// Scene-owned programs outside the material slots. All temporary
// attachments use the normal film allocator, including its resize budget.
V w_tu_air_programs(V handle,V source,V path) {
    Assets *a=assets(handle);
    if(a->air_inject.id && a->air_scan.id) return W_TRUE;
    char *fs=shader_source(source);
    if(!fs) return W_FALSE;
    Shader inject=LoadShaderFromMemory(NULL,fs);
    MemFree(fs);
    if(!valid_program(inject)) return W_FALSE;
    Shader scan=LoadShader(NULL,str(path));
    if(!valid_program(scan)) { UnloadShader(inject); return W_FALSE; }
    a->air_inject=inject;
    a->air_scan=scan;
    return W_TRUE;
}

V w_tu_air_transport(V handle,V path) {
    Assets *a=assets(handle);
    if(a->air_transport.id) return W_TRUE;
    Shader s=LoadShader(NULL,str(path));
    if(!valid_program(s)) return W_FALSE;
    a->air_transport=s;
    return W_TRUE;
}

static void air_quad(Texture2D input,Texture2D output) {
    DrawTexturePro(input,(Rectangle){0,0,input.width,-input.height},
                   (Rectangle){0,0,output.width,output.height},(Vector2){0},0,WHITE);
    EndShaderMode();
}

V w_tu_world_program(V handle,V source,V colored) {
    Assets *a=assets(handle);
    Shader *target=colored==W_TRUE ? &a->rgb_air : &a->world_air;
    if(target->id) return W_TRUE;
    char *fs=shader_source(source);
    if(!fs) return W_FALSE;
    Shader program=LoadShaderFromMemory(NULL,fs);
    MemFree(fs);
    if(!valid_program(program)) return W_FALSE;
    *target=program;
    return W_TRUE;
}

// 14 retains the first-order angular mean. 15 and 16 alternate higher
// orders. The camera grid can be resized or disabled independently.
V w_tu_world_solve(V handle,V count,V night,V shadowed,V gain,V density,V base,
                   V falloff,V order_count,V albedo,V walls,V directions,V footprint) {
    Assets *a=assets(handle);
    Shader s=a->coverage.colored ? a->rgb_air : a->world_air;
    int orders=I(order_count),n=I(count),blocked=I(walls);
    int rays=I(directions);
    int spread=footprint==W_TRUE;
    if(spread && (!a->targets[18].id || !a->targets[19].id)) return W_FALSE;
    if(rays!=6 && rays!=26) return W_FALSE;
    bool diagonal=rays==26 && blocked;
    bool colored=a->coverage.colored;
    int diag=colored ? 20 : 17;
    if(diagonal && colored && !a->targets[diag].id &&
       w_tu_target(handle,w_int(diag),w_int(512),w_int(256))!=W_TRUE) return W_FALSE;
    if(diagonal && !a->targets[diag].id) return W_FALSE;
    Texture2D links=colored ? (Texture2D){a->coverage.packed_links,512,256,1,PIXELFORMAT_UNCOMPRESSED_R32G32B32A32} : a->air_links;
    if(!s.id || !a->air_links.id || n<0 || n>LIGHTS || orders<2 || orders>6) return W_FALSE;
    for(int i=14;i<=16;i++) if(!a->targets[i].id) return W_FALSE;
    Vector4 fog={F(density),F(base),F(falloff),0};
    Vector3 light={F(night),shadowed==W_TRUE ? 1.f : 0.f,F(gain)};
    float reflectance=F(albedo);
    rlDrawRenderBatchActive();
    rlDisableColorBlend();
    int input=1;
    lighting_maps(a);
    if(diagonal && a->diagonal_dirty) {
        int stage=3,zero=0;
        BeginTextureMode(a->targets[diag]);
        BeginShaderMode(s);
        SetShaderValue(s,GetShaderLocation(s,"stage"),&stage,SHADER_UNIFORM_INT);
        // The previous gather bound extra samplers. The driver also
        // validates them on the single-input coverage pass.
        SetShaderValue(s,GetShaderLocation(s,"links"),&zero,SHADER_UNIFORM_INT);
        SetShaderValue(s,GetShaderLocation(s,"diagonals"),&zero,SHADER_UNIFORM_INT);
        SetShaderValue(s,GetShaderLocation(s,"firstOrder"),&zero,SHADER_UNIFORM_INT);
        SetShaderValue(s,GetShaderLocation(s,"shadowMap"),&zero,SHADER_UNIFORM_INT);
        SetShaderValue(s,GetShaderLocation(s,"broad"),&zero,SHADER_UNIFORM_INT);
        air_quad(links,a->targets[diag].texture);
        EndTextureMode();
        a->diagonal_dirty=false;
    }
    for(int i=0;i<orders;i++) {
        int zero=0;
        if(i && spread) {
            // The three passes widen source radiance along X, Y and Z
            // without ever filtering the extinction field or the result.
            int src=input;
            for(int axis=0;axis<3;axis++) {
                int filter=4+axis,dst=18+(axis&1);
                BeginTextureMode(a->targets[dst]);
                BeginShaderMode(s);
                SetShaderValue(s,GetShaderLocation(s,"stage"),&filter,SHADER_UNIFORM_INT);
                SetShaderValue(s,GetShaderLocation(s,"diagonals"),&zero,SHADER_UNIFORM_INT);
                SetShaderValue(s,GetShaderLocation(s,"broad"),&zero,SHADER_UNIFORM_INT);
                SetShaderValue(s,GetShaderLocation(s,"firstOrder"),&zero,SHADER_UNIFORM_INT);
                SetShaderValue(s,GetShaderLocation(s,"shadowMap"),&zero,SHADER_UNIFORM_INT);
                SetShaderValueTexture(s,GetShaderLocation(s,"links"),links);
                air_quad(a->targets[src].texture,a->targets[dst].texture);
                EndTextureMode();
                src=dst;
            }
        }
        int dest=i==0 ? 14 : input==15 ? 16 : 15;
        int stage=i==0 ? 0 : i==orders-1 ? 2 : 1;
        BeginTextureMode(a->targets[dest]);
        BeginShaderMode(s);
        SetShaderValue(s,GetShaderLocation(s,"stage"),&stage,SHADER_UNIFORM_INT);
        if(!i) {
            bind_lamps(a,s,n);
            SetShaderValueMatrix(s,GetShaderLocation(s,"lightVP"),lightVP);
            SetShaderValue(s,GetShaderLocation(s,"region"),&a->air_region,SHADER_UNIFORM_VEC4);
            SetShaderValue(s,GetShaderLocation(s,"light"),&light,SHADER_UNIFORM_VEC3);
            SetShaderValue(s,GetShaderLocation(s,"fog"),&fog,SHADER_UNIFORM_VEC4);
            SetShaderValue(s,GetShaderLocation(s,"albedo"),&reflectance,SHADER_UNIFORM_FLOAT);
            SetShaderValue(s,GetShaderLocation(s,"useWalls"),&blocked,SHADER_UNIFORM_INT);
            SetShaderValue(s,GetShaderLocation(s,"rays"),&rays,SHADER_UNIFORM_INT);
            SetShaderValue(s,GetShaderLocation(s,"spread"),&spread,SHADER_UNIFORM_INT);
        }
        // An inactive branch can still validate its sampler bindings.
        if(!i) {
            SetShaderValueTexture(s,GetShaderLocation(s,"shadowMap"),shadow.texture);
            SetShaderValue(s,GetShaderLocation(s,"diagonals"),&i,SHADER_UNIFORM_INT);
        }
        if(i) SetShaderValue(s,GetShaderLocation(s,"shadowMap"),&zero,SHADER_UNIFORM_INT);
        if(i && spread) SetShaderValueTexture(s,GetShaderLocation(s,"broad"),a->targets[18].texture);
        else SetShaderValue(s,GetShaderLocation(s,"broad"),&zero,SHADER_UNIFORM_INT);
        if(i && diagonal) SetShaderValueTexture(s,GetShaderLocation(s,"diagonals"),a->targets[diag].texture);
        SetShaderValueTexture(s,GetShaderLocation(s,"links"),links);
        if(i) SetShaderValueTexture(s,GetShaderLocation(s,"firstOrder"),a->targets[14].texture);
        else SetShaderValue(s,GetShaderLocation(s,"firstOrder"),&i,SHADER_UNIFORM_INT);
        air_quad(a->targets[input].texture,a->targets[dest].texture);
        EndTextureMode();
        input=dest;
    }
    a->world_field=input;
    unbind_lighting();
    rlEnableColorBlend();
#ifdef __APPLE__
    if(context) BeginTextureMode(canvas);
#endif
    return W_TRUE;
}

// Display a horizontal cross section directly from the active HDR
// texture. The map stays in absolute world coordinates as the grid moves.
V w_tu_air_slice(V handle,V path,V x,V y,V size,V left,V height,V back,V span,V depth) {
    Assets *a=assets(handle);
    if(!a->world_field || F(size)<=0 || F(span)<=0) return W_FALSE;
    if(!a->air_slice.id) {
        Shader program=LoadShader(NULL,str(path));
        if(!valid_program(program)) return W_FALSE;
        a->air_slice=program;
    }
    Shader s=a->air_slice;
    Texture2D src=a->targets[a->world_field].texture;
    Vector4 area={F(left),F(height),F(back),F(span)};
    float layers=F(depth);
    if(layers>0 && !a->coverage.samples) return W_FALSE;
    BeginShaderMode(s);
    SetShaderValue(s,GetShaderLocation(s,"region"),&a->air_region,SHADER_UNIFORM_VEC4);
    SetShaderValue(s,GetShaderLocation(s,"area"),&area,SHADER_UNIFORM_VEC4);
    SetShaderValue(s,GetShaderLocation(s,"layers"),&layers,SHADER_UNIFORM_FLOAT);
    int rgb=layers>0 && a->coverage.colored,zero=0;
    SetShaderValue(s,GetShaderLocation(s,"colored"),&rgb,SHADER_UNIFORM_INT);
    for(int i=0;i<2;i++) {
        int loc=GetShaderLocation(s,i ? "blue" : "green");
        if(rgb) SetShaderValueTexture(s,loc,(Texture2D){a->coverage.extra[i],2048,1024,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8});
        else SetShaderValue(s,loc,&zero,SHADER_UNIFORM_INT);
    }
    if(layers>0) src=(Texture2D){a->coverage.samples,2048,1024,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8};
    SetShaderValueTexture(s,GetShaderLocation(s,"links"),a->air_links);
    DrawTexturePro(src,(Rectangle){0,0,src.width,src.height},
                   (Rectangle){F(x),F(y),F(size),F(size)},(Vector2){0},0,WHITE);
    EndShaderMode();
    return W_TRUE;
}

// Read a cell without quantizing the scene-linear result through the
// display curve. Used only by the transport checks.
V w_tu_world_cell(V handle,V x,V y,V z) {
    Assets *a=assets(handle);
    int i=I(x),j=I(y),k=I(z);
    if(!a->world_field || i<0 || i>=64 || j<0 || j>=32 || k<0 || k>=64) return W_NIL;
    unsigned previous=rlGetActiveFramebuffer();
    rlEnableFramebuffer(a->targets[a->world_field].id);
    float rgb[4]={0};
    glReadPixels(i+64*(j&7),k+64*(j>>3),1,1,GL_RGBA,GL_FLOAT,rgb);
    rlEnableFramebuffer(previous);
    V result=w_array_new_empty();
    for(int c=0;c<3;c++) w_array_push(result,w_float(rgb[c]));
    return result;
}

// 10 temporarily holds the angular mean from injection. Reduce it into
// 11 and preserve that source throughout the recurrence in 12 and 13.
// The last pass integrates only the higher orders for the aerial resolve.
static void air_scatter(Assets *a,int orders,float albedo,float reach,float tangent,Matrix inv) {
    Shader s=a->air_transport;
    Texture2D first=a->targets[11].texture;
    Vector2 tile={first.width/8.f,first.height/4.f};
    Vector2 span={tangent*a->targets[1].texture.width/a->targets[1].texture.height,tangent};
    int input=10;
    for(int step=0;step<=orders;step++) {
        int stage=step==0 ? 0 : step==orders ? 2 : 1;
        int dest=step==0 ? 11 : input==12 ? 13 : 12;
        BeginTextureMode(a->targets[dest]);
        BeginShaderMode(s);
        SetShaderValue(s,GetShaderLocation(s,"stage"),&stage,SHADER_UNIFORM_INT);
        if(!step) {
            SetShaderValue(s,GetShaderLocation(s,"tile"),&tile,SHADER_UNIFORM_VEC2);
            SetShaderValue(s,GetShaderLocation(s,"halfSpan"),&span,SHADER_UNIFORM_VEC2);
            SetShaderValue(s,GetShaderLocation(s,"reach"),&reach,SHADER_UNIFORM_FLOAT);
            SetShaderValue(s,GetShaderLocation(s,"albedo"),&albedo,SHADER_UNIFORM_FLOAT);
            SetShaderValueMatrix(s,GetShaderLocation(s,"invVP"),inv);
            SetShaderValue(s,GetShaderLocation(s,"viewPos"),&camera.position,SHADER_UNIFORM_VEC3);
            SetShaderValueTexture(s,GetShaderLocation(s,"cameraDepth"),a->targets[1].depth);
            SetShaderValue(s,GetShaderLocation(s,"firstOrder"),&step,SHADER_UNIFORM_INT);
        } else {
            SetShaderValueTexture(s,GetShaderLocation(s,"firstOrder"),first);
            int unit=0;
            SetShaderValue(s,GetShaderLocation(s,"cameraDepth"),&unit,SHADER_UNIFORM_INT);
        }
        air_quad(a->targets[input].texture,a->targets[dest].texture);
        EndTextureMode();
        input=dest;
    }
    a->indirect_air=input;
}

// Alpha is optical opacity, so blending must stay off until the
// corresponding draw has flushed, including the second color attachment.
V w_tu_air_grid(V handle,V count,V sx,V sy,V sz,V night,V shadowed,
                V density,V base,V falloff,V reach,V gain,V bounce_count,
                V albedo,V tangent,V world_start,V isolate,V use_walls) {
    Assets *a=assets(handle);
    Texture2D atlas=a->targets[9].texture,scratch=a->targets[10].texture;
    int n=I(count),orders=I(bounce_count),multi=orders>1;
    if(!atlas.id || atlas.width!=scratch.width || atlas.height!=scratch.height ||
       !a->air_inject.id || !a->air_scan.id || n<0 || n>LIGHTS || orders<1 || orders>6 ||
       (multi && (!a->air_transport.id || !a->targets[13].id))) return W_FALSE;
    Vector4 fog={F(density),F(base),F(falloff),F(reach)};
    Vector3 sun=P(sx,sy,sz);
    Vector3 light={F(night),shadowed==W_TRUE ? 1.f : 0.f,F(gain)};
    Vector2 tile={atlas.width/8.f,atlas.height/8.f};
    Matrix inv=MatrixInvert(passVP);
    Vector3 world={F(world_start),isolate==W_TRUE,use_walls==W_TRUE};
    if(world.x<1 && !a->world_field) return W_FALSE;
    a->indirect_air=0;
    rlDrawRenderBatchActive();
    rlDisableColorBlend();
    for(int pass=0;pass<3;pass++) {
        Texture2D input=pass==0 ? a->targets[1].texture : pass==1 ? atlas : scratch;
        Shader s=pass==0 ? a->air_inject : a->air_scan;
        BeginTextureMode(a->targets[pass==1 ? 10 : 9]);
        if(pass==0 && multi) {
            glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT1,GL_TEXTURE_2D,scratch.id,0);
            rlActiveDrawBuffers(2);
        }
        BeginShaderMode(s);
        if(pass==0) {
            if(multi) SetShaderValueTexture(s,GetShaderLocation(s,"cameraDepth"),a->targets[1].depth);
            else SetShaderValue(s,GetShaderLocation(s,"cameraDepth"),&pass,SHADER_UNIFORM_INT);
            SetShaderValue(s,GetShaderLocation(s,"world"),&world,SHADER_UNIFORM_VEC3);
            if(world.x<1) {
                SetShaderValue(s,GetShaderLocation(s,"region"),&a->air_region,SHADER_UNIFORM_VEC4);
                SetShaderValueTexture(s,GetShaderLocation(s,"worldField"),a->targets[a->world_field].texture);
                SetShaderValueTexture(s,GetShaderLocation(s,"links"),a->air_links);
            } else {
                SetShaderValue(s,GetShaderLocation(s,"worldField"),&pass,SHADER_UNIFORM_INT);
                SetShaderValue(s,GetShaderLocation(s,"links"),&pass,SHADER_UNIFORM_INT);
            }
            lighting_maps(a);
            bind_lamps(a,s,n);
            SetShaderValue(s,GetShaderLocation(s,"transport"),&multi,SHADER_UNIFORM_INT);
            SetShaderValueMatrix(s,GetShaderLocation(s,"invVP"),inv);
            SetShaderValueMatrix(s,GetShaderLocation(s,"lightVP"),lightVP);
            SetShaderValue(s,GetShaderLocation(s,"viewPos"),&camera.position,SHADER_UNIFORM_VEC3);
            SetShaderValue(s,GetShaderLocation(s,"sun"),&sun,SHADER_UNIFORM_VEC3);
            SetShaderValue(s,GetShaderLocation(s,"light"),&light,SHADER_UNIFORM_VEC3);
            SetShaderValue(s,GetShaderLocation(s,"fog"),&fog,SHADER_UNIFORM_VEC4);
            SetShaderValue(s,GetShaderLocation(s,"tile"),&tile,SHADER_UNIFORM_VEC2);
            SetShaderValueTexture(s,GetShaderLocation(s,"shadowMap"),shadow.texture);
        } else SetShaderValue(s,GetShaderLocation(s,"passIndex"),&pass,SHADER_UNIFORM_INT);
        air_quad(input,atlas);
        if(pass==0) {
            unbind_lighting();
            if(multi) {
                rlActiveDrawBuffers(1);
                glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT1,GL_TEXTURE_2D,0,0);
            }
        }
        EndTextureMode();
        if(pass==0 && multi) air_scatter(a,orders,F(albedo),fog.w,F(tangent),inv);
    }
    rlEnableColorBlend();
#ifdef __APPLE__
    if(context) BeginTextureMode(canvas);
#endif
    return W_TRUE;
}
