// A single depth buffer is shared by the six 90-degree HDR views. Render
// directly to the final faces. Sampling stays disabled until all six are
// complete, including when the same shader is used inside the probe.
static void release_reflection(Reflection *r) {
    if(r->target.id) UnloadRenderTexture(r->target);
    *r=(Reflection){0};
}

static void bind_reflection(Reflection *r,Shader s,V channel) {
    int loc=GetShaderLocation(s,"reflectionSize");
    if(loc<0) return;
    float size=r->enabled && r->ready && !r->capturing && !I(channel) ? r->target.texture.width : 0;
    SetShaderValue(s,loc,&size,SHADER_UNIFORM_FLOAT);
    if(size>0) {
        SetShaderValue(s,GetShaderLocation(s,"reflectionEye"),&r->eye,SHADER_UNIFORM_VEC3);
        SetShaderValue(s,GetShaderLocation(s,"reflectionLow"),&r->low,SHADER_UNIFORM_VEC3);
        SetShaderValue(s,GetShaderLocation(s,"reflectionHigh"),&r->high,SHADER_UNIFORM_VEC3);
    }
}

V w_tu_reflection_enabled(V handle,V enabled) {
    assets(handle)->reflection.enabled=enabled==W_TRUE;
    return W_NIL;
}

V w_tu_reflection(V handle,V pixels,V x,V y,V z,V lx,V ly,V lz,V hx,V hy,V hz) {
    Reflection *r=&assets(handle)->reflection;
    int n=I(pixels);
    if(n<32 || n>1024 || (n&(n-1))) return W_FALSE;
    if(n!=r->target.texture.width) {
        RenderTexture2D next={0};
        int format=PIXELFORMAT_UNCOMPRESSED_R16G16B16A16;
        unsigned old=rlGetActiveFramebuffer();
        next.id=rlLoadFramebuffer();
        if(!next.id) return W_FALSE;
        // raylib's null-data cube allocator rejects RGBA16F.
        next.texture=(Texture2D){0,n,n,1,format};
        glGenTextures(1,&next.texture.id);
        glBindTexture(GL_TEXTURE_CUBE_MAP,next.texture.id);
        for(int i=0;i<6;i++)
            glTexImage2D(GL_TEXTURE_CUBE_MAP_POSITIVE_X+i,0,GL_RGBA16F,n,n,0,GL_RGBA,GL_HALF_FLOAT,NULL);
        glTexParameteri(GL_TEXTURE_CUBE_MAP,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_CUBE_MAP,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_CUBE_MAP,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_CUBE_MAP,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_CUBE_MAP,GL_TEXTURE_WRAP_R,GL_CLAMP_TO_EDGE);
        glBindTexture(GL_TEXTURE_CUBE_MAP,0);
        next.depth=(Texture2D){rlLoadTextureDepth(n,n,true),n,n,1,19};
        rlFramebufferAttach(next.id,next.depth.id,RL_ATTACHMENT_DEPTH,RL_ATTACHMENT_RENDERBUFFER,0);
        rlFramebufferAttach(next.id,next.texture.id,RL_ATTACHMENT_COLOR_CHANNEL0,RL_ATTACHMENT_CUBEMAP_POSITIVE_X,0);
        bool ok=next.texture.id && next.depth.id && rlFramebufferComplete(next.id);
        rlEnableFramebuffer(old);
        if(!ok) { UnloadRenderTexture(next); return W_FALSE; }
        release_reflection(r);
        r->target=next;
    }
    r->eye=P(x,y,z);
    r->low=P(lx,ly,lz);
    r->high=P(hx,hy,hz);
    r->ready=false;
    r->enabled=true;
    return W_TRUE;
}

V w_tu_reflection_begin(V handle,V face) {
    Reflection *r=&assets(handle)->reflection;
    int i=I(face);
    if(i<0 || i>=6 || !r->target.id || r->capturing) {
        w_raise(w_string("Invalid reflection face"));
        return W_NIL;
    }
    r->capturing=true;
    BeginTextureMode(r->target);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_CUBE_MAP_POSITIVE_X+i,r->target.texture.id,0);
    ClearBackground(BLANK);
    return W_NIL;
}

V w_tu_reflection_camera(V handle,V face) {
    Reflection *r=&assets(handle)->reflection;
    static const Vector3 dir[]={{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
    static const Vector3 up[]={{0,-1,0},{0,-1,0},{0,0,1},{0,0,-1},{0,-1,0},{0,-1,0}};
    int i=I(face);
    if(i<0 || i>=6 || !r->capturing) { w_raise(w_string("Invalid reflection camera")); return W_NIL; }
    camera=(Camera3D){r->eye,Vector3Add(r->eye,dir[i]),up[i],90,CAMERA_PERSPECTIVE};
    return W_NIL;
}

V w_tu_reflection_end(V handle) {
    assets(handle)->reflection.capturing=false;
    return w_tu_target_end();
}

V w_tu_reflection_publish(V handle) {
    Reflection *r=&assets(handle)->reflection;
    glEnable(GL_TEXTURE_CUBE_MAP_SEAMLESS);
    glBindTexture(GL_TEXTURE_CUBE_MAP,r->target.texture.id);
    glGenerateMipmap(GL_TEXTURE_CUBE_MAP);
    glTexParameteri(GL_TEXTURE_CUBE_MAP,GL_TEXTURE_MIN_FILTER,GL_LINEAR_MIPMAP_LINEAR);
    glBindTexture(GL_TEXTURE_CUBE_MAP,0);
    r->ready=true;
    return W_NIL;
}
