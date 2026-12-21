// Bounded back-to-front peeling. Each pixel compares against the prior
// winning depth, including self-overlap within one draw. Two Z buffers
// suffice for any budget. On the last pass favor the frontmost surface.
static void free_glass_images(Glass *g) {
    glDeleteTextures(2,g->depth);
    GLuint layers[]={g->light,g->pass,g->behind,g->moments};
    glDeleteTextures(4,layers);
    g->moments=0;
    g->light=g->pass=g->behind=g->depth[0]=g->depth[1]=0;
    g->width=g->height=0;
}
static void release_glass(Glass *g) {
    if(!g->program) return;
    free_glass_images(g);
    glDeleteFramebuffers(1,&g->draw);
    glDeleteFramebuffers(1,&g->composite);
    glDeleteVertexArrays(1,&g->vao);
    glDeleteProgram(g->program);
    *g=(Glass){0};
}

V w_tu_glass(V handle,V source) {
    Glass *g=&assets(handle)->glass;
    if(g->program) return W_TRUE;
    char *fs=shader_source(source);
    if(!fs) return W_FALSE;
    GLuint vertex=air_stage(GL_VERTEX_SHADER,"#version 330\nvoid main(){gl_Position=vec4(4.*vec2(gl_VertexID&1,gl_VertexID>>1)-1.,0.,1.);}");
    GLuint fragment=air_stage(GL_FRAGMENT_SHADER,fs);
    MemFree(fs);
    g->program=air_link(vertex,fragment);
    if(vertex) glDeleteShader(vertex);
    if(fragment) glDeleteShader(fragment);
    if(!g->program) return W_FALSE;
    glGenVertexArrays(1,&g->vao);
    glGenFramebuffers(1,&g->draw);
    glGenFramebuffers(1,&g->composite);
    const char *names[]={"lightLayer","passLayer","behind","opaqueDepth","surfaceDepth","moments","reflectionMap"};
    for(int i=0;i<7;i++) g->source[i]=glGetUniformLocation(g->program,names[i]);
    g->weighted_loc=glGetUniformLocation(g->program,"weighted");
    g->inverse=glGetUniformLocation(g->program,"inverseVP");
    g->cube_size=glGetUniformLocation(g->program,"reflectionSize");
    g->origin=glGetUniformLocation(g->program,"reflectionEye");
    g->low=glGetUniformLocation(g->program,"reflectionLow");
    g->high=glGetUniformLocation(g->program,"reflectionHigh");
    if(g->vao && g->draw && g->composite) return W_TRUE;
    release_glass(g);
    return W_FALSE;
}
static bool glass_images(Glass *g,int w,int h,bool needs_copy) {
    if(g->width==w && g->height==h && (g->moments!=0)==g->weighted &&
       (!needs_copy || g->behind)) return true;
    free_glass_images(g);
    if(g->weighted) g->moments=air_image(GL_RGBA32F,w,h,GL_RGBA,GL_FLOAT);
    else for(int k=0;k<2;k++) g->depth[k]=air_image(GL_DEPTH_COMPONENT32F,w,h,GL_DEPTH_COMPONENT,GL_FLOAT);
    GLenum format=g->weighted ? GL_RGBA32F : GL_RGBA16F;
    g->light=air_image(format,w,h,GL_RGBA,GL_FLOAT);
    g->pass=air_image(format,w,h,GL_RGBA,GL_FLOAT);
    if(needs_copy) g->behind=air_image(GL_RGBA16F,w,h,GL_RGBA,GL_FLOAT);
    if(!g->light || !g->pass || (needs_copy && !g->behind) || (g->weighted ? !g->moments : (!g->depth[0] || !g->depth[1]))) return false;
    if(needs_copy) {
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
    }
    glBindFramebuffer(GL_FRAMEBUFFER,g->draw);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,g->light,0);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT1,GL_TEXTURE_2D,g->pass,0);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT3,GL_TEXTURE_2D,g->moments,0);
    GLenum outputs[]={GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1,GL_NONE,GL_COLOR_ATTACHMENT3};
    glDrawBuffers(g->weighted ? 4 : 2,outputs);
    g->width=w;
    g->height=h;
    return true;
}

// Project the complete posed bounds with the jittered camera. A near
// crossing or unconstrained wind tag conservatively retains the frame.
static void glass_region(Assets *a,Matrix vp,int w,int h,int *rect) {
    if(!a->glass.crop) return;
    float x0=w,y0=h,x1=0,y1=0;
    for(int k=0;k<a->queued;k++) {
        Transparent *t=a->transparent+k;
        if(t->draw.flags&8192) return;
        Matrix m=MatrixMultiply(t->world,vp);
        Vector3 l=t->bounds.min,u=t->bounds.max;
        for(int i=0;i<8;i++) {
            Vector4 q=QuaternionTransform((Vector4){i&1?u.x:l.x,i&2?u.y:l.y,i&4?u.z:l.z,1},m);
            if(q.w<=.00001f) return;
            float x=(q.x/q.w+1)*.5f*w,y=(q.y/q.w+1)*.5f*h;
            x0=fminf(x0,x); x1=fmaxf(x1,x);
            y0=fminf(y0,y); y1=fmaxf(y1,y);
        }
    }
    rect[0]=(int)fmaxf(0,floorf(x0)-2);
    rect[1]=(int)fmaxf(0,floorf(y0)-2);
    rect[2]=(int)fminf(w,ceilf(x1)+2)-rect[0];
    rect[3]=(int)fminf(h,ceilf(y1)+2)-rect[1];
}
// Use identical material evaluation (including UVs, pose, opacity and
// custom normals) for lamp samples and both transparency techniques.
static void optical_draw(Assets *a,Transparent *t,int mode,Matrix vp,Vector3 scale,float shift) {
    Shader s=t->draw.shader;
    const DrawUniforms *u=t->draw.uniforms;
    int unit=mode==1 ? 10 : 0,off=0;
    SetShaderValue(s,u->peel_tex,&unit,SHADER_UNIFORM_INT);
    SetShaderValue(s,u->peel,&mode,SHADER_UNIFORM_INT);
    SetShaderValue(s,u->layer_scale,&scale,SHADER_UNIFORM_VEC3);
    SetShaderValue(s,u->shift,&shift,SHADER_UNIFORM_FLOAT);
    SetShaderValueMatrix(s,u->optical_vp,vp);
    submit(a,t->draw,&t->world,1,false);
    SetShaderValue(s,u->layer_scale,&(Vector3){0},SHADER_UNIFORM_VEC3);
    SetShaderValue(s,u->peel,&off,SHADER_UNIFORM_INT);
    SetShaderValue(s,u->peel_tex,&off,SHADER_UNIFORM_INT);
}

static bool draw_glass(Assets *a,Vector3 scale) {
    Glass *g=&a->glass;
    Texture2D depth=a->targets[1].depth;
    int w=depth.width,h=depth.height,box[]={0,0,w,h};
    Matrix vp=MatrixMultiply(rlGetMatrixModelview(),rlGetMatrixProjection());
    glass_region(a,vp,w,h,box);
    // Include the maximum displacement and bilinear guard in the copy.
    int x=box[0],y=box[1],rw=box[2],rh=box[3];
    int pad=g->wide ? (w+1)/2+2 : 50;
    int l=x>pad ? x-pad : 0,b=y>pad ? y-pad : 0;
    int right=x+rw+pad<w ? x+rw+pad : w,top=y+rh+pad<h ? y+rh+pad : h;
    g->pixels=(int64_t)rw*rh*g->layers;
    // The TAA reactive-mask reference is already an exact HDR copy of
    // the first background. Only later peels need to copy it again.
    bool reuse=g->crop && a->watch_blends && a->has_blends;
    g->copied=(int64_t)(right-l)*(top-b)*(g->layers-(int)reuse);
    scale.x=1.f/w; scale.y=1.f/h;
    rlDrawRenderBatchActive();
    GLuint original=rlGetActiveFramebuffer();
    GLuint color=a->targets[a->air_layers ? 8 : 1].texture.id;
    glActiveTexture(GL_TEXTURE0);
    bool ok=glass_images(g,w,h,!reuse || g->layers>1);
    glBindFramebuffer(GL_FRAMEBUFFER,g->composite);
    // An alias without the opaque depth attachment allows safe reads
    // from that texture during foreground rejection.
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,color,0);
    ok=ok && glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    glEnable(GL_SCISSOR_TEST);
    glScissor(x,y,rw,rh);
    glDisable(GL_BLEND);
    Reflection *r=&a->reflection;
    for(int j=0;ok && j<g->layers;j++) {
        bool last=j==g->layers-1;
        GLuint limit=j ? g->depth[(j-1)&1] : depth.id;
        glBindFramebuffer(GL_FRAMEBUFFER,g->draw);
        glFramebufferTexture2D(GL_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,g->weighted ? depth.id : g->depth[j&1],0);
        ok=glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
        if(!ok) break;
        glEnable(GL_DEPTH_TEST);
        glDepthFunc(last ? GL_LESS : GL_GREATER);
        if(g->weighted) {
            glDepthMask(GL_FALSE);
            glClearBufferfv(GL_COLOR,0,(float[4]){0});
            glClearBufferfv(GL_COLOR,1,(float[4]){0});
            glClearBufferfv(GL_COLOR,3,(float[4]){0});
            glEnable(GL_BLEND);
            glBlendFunc(GL_ONE,GL_ONE);
        } else {
            glClearBufferfv(GL_DEPTH,0,(float[]){last ? 1.f : 0.f});
            glClearBufferfv(GL_COLOR,1,(float[]){-1,0,0,0});
            glActiveTexture(GL_TEXTURE10);
            glBindTexture(GL_TEXTURE_2D,limit);
            glActiveTexture(GL_TEXTURE0);
        }
        for(int k=0;k<a->queued;k++)
            optical_draw(a,a->transparent+k,g->weighted ? 2 : 1,vp,scale,pad-2);
        if(g->weighted) {
            glDepthMask(GL_TRUE);
            glFramebufferTexture2D(GL_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,0,0);
            glBlendFunc(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA);
            glDisable(GL_BLEND);
        }
        glDisable(GL_DEPTH_TEST);
        glBindFramebuffer(GL_FRAMEBUFFER,g->composite);
        GLuint behind=g->behind;
        if(reuse && j==0) behind=a->targets[7].texture.id;
        else {
            glActiveTexture(GL_TEXTURE0);
            glBindTexture(GL_TEXTURE_2D,g->behind);
            glCopyTexSubImage2D(GL_TEXTURE_2D,0,l,b,l,b,right-l,top-b);
        }
        glUseProgram(g->program);
        glUniform1i(g->weighted_loc,g->weighted);
        glUniform1i(g->source[6],7);
        glUniform1f(g->cube_size,g->room ? r->target.texture.width : 0.f);
        if(g->room) {
            glUniformMatrix4fv(g->inverse,1,GL_FALSE,MatrixToFloatV(MatrixInvert(vp)).v);
            glUniform3f(g->origin,r->eye.x,r->eye.y,r->eye.z);
            glUniform3f(g->low,r->low.x,r->low.y,r->low.z);
            glUniform3f(g->high,r->high.x,r->high.y,r->high.z);
        }
        GLuint inputs[]={g->light,g->pass,behind,depth.id,g->weighted ? depth.id : g->depth[j&1],
                         g->weighted ? g->moments : g->light};
        for(int i=0;i<6;i++) {
            glActiveTexture(GL_TEXTURE0+i);
            glBindTexture(GL_TEXTURE_2D,inputs[i]);
            glUniform1i(g->source[i],i);
        }
        glBindVertexArray(g->vao);
        glDrawArrays(GL_TRIANGLES,0,3);
        a->calls++;
        glBindVertexArray(0);
        glUseProgram(0);
        for(int i=5;i>=0;i--) {
            glActiveTexture(GL_TEXTURE0+i);
            glBindTexture(GL_TEXTURE_2D,0);
        }
    }
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,0,0);
    glBindFramebuffer(GL_FRAMEBUFFER,original);
    glEnable(GL_DEPTH_TEST);
    glDepthFunc(GL_LEQUAL);
    glDisable(GL_SCISSOR_TEST);
    glEnable(GL_BLEND);
    return ok;
}
