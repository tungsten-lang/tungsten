// One scene-owned RGBA8 atlas. Each tile is an independent perspective
// projection. Scissor clears preserve every unchanged face and its depth.
static bool resize_local_map(RenderTexture2D *map,int size,bool rgb,bool change) {
    if(map->texture.width!=size || change) {
        unsigned int previous=rlGetActiveFramebuffer();
        RenderTexture2D next={0};
        if(size) {
            next=shadow_target(size,rgb);
            if(!IsRenderTextureValid(next) || !rlFramebufferComplete(next.id)) {
                if(next.id) UnloadRenderTexture(next);
                rlEnableFramebuffer(previous);
                return false;
            }
            SetTextureFilter(next.texture,TEXTURE_FILTER_POINT);
            SetTextureWrap(next.texture,TEXTURE_WRAP_CLAMP);
        }
        if(map->id) UnloadRenderTexture(*map);
        *map=next;
        rlEnableFramebuffer(previous);
    }
    return true;
}

V w_tu_local_map(V handle,V pixels,V columns,V stationary,V layered) {
    Assets *a=assets(handle);
    int p=I(pixels), cols=I(columns), count=I(stationary);
    if((p!=0 && p!=64 && p!=128 && p!=256) || cols<0 || cols>41 ||
       p*cols>4096 || count<0 || count>256 || (!p)!=(!cols)) return W_FALSE;
    bool change=a->local_rgb!=a->rgb_shadows;
    if(!resize_local_map(&a->local_map,p*cols,a->rgb_shadows,change) ||
       !resize_local_map(&a->local_base,layered==W_TRUE ? p*cols : 0,a->rgb_shadows,change)) return W_FALSE;
    a->local_rgb=a->rgb_shadows;
    a->local_layout[0]=p;
    a->local_layout[1]=cols;
    a->local_layout[2]=count;
    return W_TRUE;
}

V w_tu_local_filter(V handle,V radius,V boundary) {
    assets(handle)->local_disk=XY(radius,boundary);
    return W_NIL;
}

V w_tu_local_snapshot(V handle) {
    RenderTexture2D t=assets(handle)->local_map;
    if(!t.id) return W_NIL;
    int size=t.texture.width;
    V bytes=w_bytes_new((int64_t)size*size*4);
    unsigned int prior=rlGetActiveFramebuffer();
    rlEnableFramebuffer(t.id);
    glReadPixels(0,0,size,size,GL_RGBA,GL_UNSIGNED_BYTE,w_as_array(bytes)->slots);
    rlEnableFramebuffer(prior);
    return bytes;
}

// Display a live light without reading its pixels back or disturbing
// the shadow framebuffer. Only sample fully allocated cube faces.
V w_tu_lamp_panorama(V handle,V index,V x,V y,V width,V height) {
    Assets *a=assets(handle);
    int lamp=I(index),cols=a->local_layout[1];
    Shader s=a->lamp_panorama;
    Texture2D src=a->local_map.texture;
    if(!s.id || !src.id || lamp<0 || lamp>=cols*cols/6 || F(width)<=0 || F(height)<=0) return W_FALSE;
    BeginShaderMode(s);
    SetShaderValue(s,GetShaderLocation(s,"localLayout"),a->local_layout,SHADER_UNIFORM_IVEC3);
    SetShaderValue(s,GetShaderLocation(s,"lampIndex"),&lamp,SHADER_UNIFORM_INT);
    DrawTexturePro(src,(Rectangle){0,0,src.width,src.height},
                   (Rectangle){F(x),F(y),F(width),F(height)},(Vector2){0},0,WHITE);
    EndShaderMode();
    return W_TRUE;
}

V w_tu_local_begin(V handle,V instancing,V bake,V segment_culling,V record,V clear_all,V solid,V sphere,V seconds) {
    Assets *a=assets(handle);
    start_pass(a,instancing);
    a->segment_culling=segment_culling==W_TRUE;
    // Both shortcuts require the stock radial distance contract. A custom
    // depth shader or a failed variant link keeps the complete draw path.
    if(a->local_program.shader.id) {
        if(solid==W_TRUE) a->solid_depth=&a->local_program;
        a->local_sphere=sphere==W_TRUE;
    }
    a->shadow_seconds=F(seconds);
    a->recording=record==W_TRUE;
    a->clear_all=clear_all==W_TRUE;
    BeginTextureMode(bake==W_TRUE ? a->local_base : a->local_map);
    // With no cached faces, a single clear covers the entire atlas.
    // The viewport and clip planes bound each subsequent triangle draw.
    if(a->rgb_shadows) glBlendEquation(GL_MIN);
    if(a->clear_all) ClearBackground(WHITE);
    BeginMode3D((Camera3D){{0,0,0},{0,0,-1},{0,1,0},90,CAMERA_PERSPECTIVE});
    if(!a->clear_all) rlEnableScissorTest();
    return W_NIL;
}

// Copy color and depth together before the first moving draw. Blitting
// between individual faces repeatedly breaks the render pass on tile GPUs.
static void restore_local(Assets *a,int x,int y,int right,int top) {
    rlBindFramebuffer(RL_READ_FRAMEBUFFER,a->local_base.id);
    rlBlitFramebuffer(x,y,right,top,x,y,right,top,0x4000 | 0x0100);
    rlBindFramebuffer(RL_READ_FRAMEBUFFER,a->local_map.id);
}

V w_tu_local_restore(V handle,V left,V bottom,V right,V top) {
    Assets *a=assets(handle);
    int x=I(left),y=I(bottom),r=I(right),t=I(top),size=a->local_layout[0]*a->local_layout[1];
    if(!a->local_base.id || x<0 || y<0 || r<=x || t<=y || r>size || t>size ||
       rlGetActiveFramebuffer()!=a->local_map.id) return W_FALSE;
    rlDisableScissorTest();
    restore_local(a,x,y,r,t);
    if(!a->clear_all) rlEnableScissorTest();
    return W_TRUE;
}

V w_tu_local_face(V handle,V index,V face,V x,V y,V z,V range,V radius,V restore,V restored) {
    static const Vector3 axes[6]={{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
    Assets *a=assets(handle);
    int p=a->local_layout[0], cols=a->local_layout[1], f=I(face), id=I(index);
    if(f<0 || f>=6 || id<0 || id>=268 || id*6+f>=cols*cols) {
        w_raise(w_string("Invalid local shadow face")); return W_NIL;
    }
    int tile=id*6+f, u=tile%cols*p, v=tile/cols*p;
    // A matching model matrix on another face still needs a new MVP.
    end_cells(a);
    rlViewport(u,v,p,p);
    if(!a->clear_all) rlScissor(u,v,p,p);
    if(restore==W_TRUE) {
        // Restore both the encoded radial distance and the depth test.
        // rlBlitFramebuffer takes opposite corners, not width and height.
        restore_local(a,u,v,u+p,v+p);
    } else if(restored!=W_TRUE && !a->clear_all) ClearBackground(WHITE);
    Vector3 eye=P(x,y,z);
    Vector3 up=axes[f].y ? (Vector3){0,0,1} : (Vector3){0,1,0};
    Matrix view=MatrixLookAt(eye,Vector3Add(eye,axes[f]),up);
    // Include one texel of overscan for seamless 2x2 depth filtering.
    float farZ=F(range), nearZ=fmaxf(.001f*farZ,.5f*F(radius));
    float h=nearZ*p/(p-2);
    Matrix projection=MatrixFrustum(-h,h,-h,h,nearZ,farZ);
    rlSetMatrixModelview(view);
    rlSetMatrixProjection(projection);
    passVP=MatrixMultiply(view,projection);
    Shader s=a->shaders[0];
    Vector4 origin={eye.x,eye.y,eye.z,1.f/farZ};
    float exclude=F(radius);
    a->localOrigin=origin;
    a->local_reach=farZ;
    a->localRadius=exclude;
    rlEnableShader(s.id);
    rlSetUniform(a->uniforms[0].origin,&origin,RL_SHADER_UNIFORM_VEC4,1);
    rlSetUniform(a->uniforms[0].radius,&exclude,RL_SHADER_UNIFORM_FLOAT,1);
    rlDisableShader();
    return replay_draws(a);
}

V w_tu_local_end(V handle) {
    Assets *a=assets(handle);
    end_cells(a);
    a->solid_depth=NULL;
    a->local_sphere=false;
    a->segment_culling=false;
    a->recording=false;
    Shader s=a->shaders[0];
    Vector4 sun={0};
    a->localOrigin=sun;
    a->localRadius=0;
    SetShaderValue(s,a->uniforms[0].origin,&sun,SHADER_UNIFORM_VEC4);
    rlDisableScissorTest();
    return w_tu_finish(handle,W_TRUE);
}
