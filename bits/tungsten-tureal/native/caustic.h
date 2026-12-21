// Launch from the lamp, independent of camera visibility. The depth
// attachment first rejects opaque blockers, then selects the front lens.
static void free_caustic(Caustic *c) {
    GLuint fb[]={c->sample.id,c->focus,c->receive};
    GLuint tex[]={c->sample.texture.id,c->sample.depth.id,c->tint,c->energy};
    glDeleteFramebuffers(3,fb);
    glDeleteTextures(4,tex);
    if(c->rays) glDeleteProgram(c->rays);
    if(c->apply) glDeleteProgram(c->apply);
    *c=(Caustic){0};
}

static GLuint beam_program(const char *vs,const char *fs) {
    GLuint v=air_stage(GL_VERTEX_SHADER,vs),f=air_stage(GL_FRAGMENT_SHADER,fs);
    GLuint id=air_link(v,f);
    if(v) glDeleteShader(v);
    if(f) glDeleteShader(f);
    return id;
}

V w_tu_beam_limit(V handle,V count) {
    Assets *a=assets(handle);
    int n=I(count);
    if(n<0 || n>4) return W_FALSE;
    for(int i=n;i<4;i++) a->caustic[i].active=false;
    return W_TRUE;
}

V w_tu_caustic(V handle,V index,V size,V vertex,V fragment,V receive) {
    int slot=I(index),n=I(size);
    if(slot<0 || slot>=4) return W_FALSE;
    Caustic *c=assets(handle)->caustic+slot;
    if(n<32 || n>1024) return W_FALSE;
    if(c->sample.texture.width==n) return W_TRUE;
    Caustic next={0};
    char *vs=shader_source(vertex),*fs=shader_source(fragment),*out=shader_source(receive);
    if(vs && fs && out) {
        next.rays=beam_program(vs,fs);
        if(!slot) next.apply=beam_program("#version 330\nvoid main(){gl_Position=vec4(4.*vec2(gl_VertexID&1,gl_VertexID>>1)-1.,0.,1.);}",out);
    }
    MemFree(vs); MemFree(fs); MemFree(out);
    if(!next.rays || (!slot && !next.apply)) { free_caustic(&next); return W_FALSE; }
    GLuint saved=rlGetActiveFramebuffer();
    glGenFramebuffers(1,&next.sample.id);
    glGenFramebuffers(1,&next.focus);
    if(!slot) glGenFramebuffers(1,&next.receive);
    next.sample.texture=(Texture2D){air_image(GL_RGBA16F,n,n,GL_RGBA,GL_FLOAT),n,n,1,PIXELFORMAT_UNCOMPRESSED_R16G16B16A16};
    next.sample.depth=(Texture2D){air_image(GL_DEPTH_COMPONENT32F,n,n,GL_DEPTH_COMPONENT,GL_FLOAT),n,n,1,19};
    next.tint=air_image(GL_RGBA16F,n,n,GL_RGBA,GL_FLOAT);
    next.energy=air_image(GL_RGBA16F,n,n,GL_RGBA,GL_FLOAT);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
    glBindTexture(GL_TEXTURE_2D,0);
    glBindFramebuffer(GL_FRAMEBUFFER,next.sample.id);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,next.sample.texture.id,0);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT1,GL_TEXTURE_2D,next.tint,0);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,next.sample.depth.id,0);
    glDrawBuffers(2,(GLenum[]){GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1});
    bool ok=glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    glBindFramebuffer(GL_FRAMEBUFFER,next.focus);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,next.energy,0);
    ok=ok && (slot || next.receive) && next.sample.depth.id && glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    glBindFramebuffer(GL_FRAMEBUFFER,saved);
    if(!ok) { free_caustic(&next); return W_FALSE; }
    free_caustic(c);
    *c=next;
    return W_TRUE;
}

V w_tu_beam_begin(V handle,V index,V x,V y,V z,V dx,V dy,V dz,V red,V green,V blue,V inner,V outer,V range,V target,V tolerance) {
    if((unsigned)I(index)>=4) return W_NIL;
    Caustic *c=assets(handle)->caustic+I(index);
    c->origin=P(x,y,z);
    c->axis=P(dx,dy,dz);
    c->power=P(red,green,blue);
    c->cone=(Vector4){F(inner),F(outer),F(range),F(target)};
    c->tolerance=F(tolerance);
    c->active=false;
    camera=(Camera3D){c->origin,Vector3Add(c->origin,c->axis),fabsf(c->axis.y)>.99f ?
        (Vector3){1,0,0} : (Vector3){0,1,0},2*acosf(c->cone.y)*RAD2DEG,CAMERA_PERSPECTIVE};
    BeginTextureMode(c->sample);
    glDrawBuffer(GL_COLOR_ATTACHMENT0);
    glClear(GL_DEPTH_BUFFER_BIT);
    return W_NIL;
}

static void beam_texture(GLuint program,const char *name,int unit,GLuint id) {
    glActiveTexture(GL_TEXTURE0+unit);
    glBindTexture(GL_TEXTURE_2D,id);
    glUniform1i(glGetUniformLocation(program,name),unit);
}
static void beam_transform(GLuint program,const char *name,Matrix m) {
    glUniformMatrix4fv(glGetUniformLocation(program,name),1,GL_FALSE,MatrixToFloatV(m).v);
}
static void beam_end(void) {
    glBindVertexArray(0);
    glUseProgram(0);
    for(int i=4;i>=0;i--) {
        glActiveTexture(GL_TEXTURE0+i);
        glBindTexture(GL_TEXTURE_2D,0);
    }
    glEnable(GL_DEPTH_TEST);
    glBlendFunc(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA);
}

V w_tu_beam_focus(V handle,V index) {
    if((unsigned)I(index)>=4) return W_NIL;
    Assets *a=assets(handle);
    Caustic *c=a->caustic+I(index);
    end_cells(a);
    rlDrawRenderBatchActive();
    glDrawBuffers(2,(GLenum[]){GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1});
    glClearBufferfv(GL_COLOR,0,(float[4]){0});
    glClearBufferfv(GL_COLOR,1,(float[4]){0});
    glDisable(GL_BLEND);
    a->glass.enabled=true;
    c->vp=passVP;
    for(int k=0;k<a->queued;k++) {
        Transparent *t=a->transparent+k;
        if(t->draw.layer.mode==BLEND && t->draw.slab.x>0.f && t->draw.uniforms->peel>=0) {
            optical_draw(a,t,3,c->vp,(Vector3){0},0);
            c->active=true;
        }
    }
    a->glass.enabled=false;
    glEnable(GL_BLEND);
    if(!c->active) return W_NIL;
    glBindFramebuffer(GL_FRAMEBUFFER,c->focus);
    glClearBufferfv(GL_COLOR,0,(float[4]){0});
    glDisable(GL_DEPTH_TEST);
    glBlendFunc(GL_ONE,GL_ONE);
    glEnable(GL_PROGRAM_POINT_SIZE);
    GLuint s=c->rays;
    glUseProgram(s);
    beam_transform(s,"beam",c->vp);
    beam_transform(s,"inverseBeam",MatrixInvert(c->vp));
    glUniform3fv(glGetUniformLocation(s,"source"),1,&c->origin.x);
    glUniform3fv(glGetUniformLocation(s,"axis"),1,&c->axis.x);
    glUniform3fv(glGetUniformLocation(s,"power"),1,&c->power.x);
    glUniform4fv(glGetUniformLocation(s,"cone"),1,&c->cone.x);
    beam_texture(s,"normals",0,c->sample.texture.id);
    beam_texture(s,"filterMap",1,c->tint);
    beam_texture(s,"lampDepth",2,c->sample.depth.id);
    glBindVertexArray(a->glass.vao);
    int n=c->sample.texture.width;
    glDrawArrays(GL_POINTS,0,n*n);
    glDisable(GL_PROGRAM_POINT_SIZE);
    beam_end();
    glBindFramebuffer(GL_FRAMEBUFFER,c->sample.id);
    return W_NIL;
}

static void receive_caustic(Assets *a) {
    Caustic *c=a->caustic;
    int count=0;
    float planes[16],tolerance[4],matrices[64];
    GLuint lights[4];
    for(int i=0;i<4;i++) {
        Caustic *light=c+i;
        if(!light->active) continue;
        memcpy(matrices+16*count,MatrixToFloatV(light->vp).v,16*sizeof(float));
        memcpy(planes+4*count,&light->axis,3*sizeof(float));
        planes[4*count+3]=-Vector3DotProduct(light->origin,light->axis)-light->cone.w;
        tolerance[count]=light->tolerance;
        lights[count++]=light->energy;
    }
    if(!count) return;
    GLuint s=c->apply;
    rlDrawRenderBatchActive();
    glBindFramebuffer(GL_FRAMEBUFFER,c->receive);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,a->targets[1].texture.id,0);
    glDisable(GL_DEPTH_TEST);
    glBlendFunc(GL_ONE,GL_ONE);
    glUseProgram(s);
    // Reconstruct world position once even when receiver bands overlap.
    beam_transform(s,"inverseCamera",MatrixInvert(passVP));
    glUniform1i(glGetUniformLocation(s,"beamCount"),count);
    glUniformMatrix4fv(glGetUniformLocation(s,"beam[0]"),count,GL_FALSE,matrices);
    glUniform4fv(glGetUniformLocation(s,"plane[0]"),count,planes);
    glUniform1fv(glGetUniformLocation(s,"tolerance[0]"),count,tolerance);
    beam_texture(s,"sceneDepth",0,a->targets[1].depth.id);
    const char *names[]={"energy0","energy1","energy2","energy3"};
    for(int i=0;i<count;i++) beam_texture(s,names[i],1+i,lights[i]);
    glBindVertexArray(a->glass.vao);
    glDrawArrays(GL_TRIANGLES,0,3);
    a->calls++;
    beam_end();
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,0,0);
    glBindFramebuffer(GL_FRAMEBUFFER,a->targets[1].id);
}
