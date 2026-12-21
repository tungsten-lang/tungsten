// Pattern creation may only claim unused slots. A failed upload releases
// just these resources, leaving the scene's other materials intact.
V w_tu_pattern_free(V handle,V program,V target) {
    Assets *a=assets(handle);
    int i=slot(target);
    if(i+1>=SLOTS || a->shaders[slot(program)].id) return W_FALSE;
    for(int k=0;k<CHANNELS;k++)
        if(a->textures[i][k].id || a->textures[i+1][k].id) return W_FALSE;
    return W_TRUE;
}

V w_tu_release_pattern(V handle,V program,V target) {
    Assets *a=assets(handle);
    int i=slot(target);
    if(i+1>=SLOTS) return W_FALSE;
    clear_maps(a->textures[i]);
    clear_maps(a->textures[i+1]);
    a->alpha_revision[i]++;
    a->alpha_revision[i+1]++;
    return w_tu_drop_shader(handle,program);
}

// A full-screen triangle writes directly into the scene's base color
// texture. No readback or copy on the path from generator to 3D material.
V w_tu_pattern(V handle,V program,V target,V seconds,V delta,V frame,V mx,V my,V origin_x,V origin_y) {
    Assets *a=assets(handle);
    int i=slot(target);
    if(i+1>=SLOTS) return W_FALSE;
    GLuint id=a->shaders[slot(program)].id;
    Texture2D output=a->textures[i][0], *inputs=a->textures[i+1];
    if(!id || !output.id || output.format!=PIXELFORMAT_UNCOMPRESSED_R8G8B8A8) return W_FALSE;
    for(int k=0;k<4;k++) if(!inputs[k].id || inputs[k].id==output.id) return W_FALSE;

    rlDrawRenderBatchActive();
    if(!a->pattern_fbo) glGenFramebuffers(1,&a->pattern_fbo);
    if(!a->pattern_vao) glGenVertexArrays(1,&a->pattern_vao);
    if(!a->pattern_fbo || !a->pattern_vao) return W_FALSE;
    GLint fbo;
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING,&fbo);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,a->pattern_fbo);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,output.id,0);
    if(glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE) {
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER,fbo);
        return W_FALSE;
    }

    GLint viewport[4],program_id,vao,unit,textures[4];
    glGetIntegerv(GL_VIEWPORT,viewport);
    glGetIntegerv(GL_CURRENT_PROGRAM,&program_id);
    glGetIntegerv(GL_VERTEX_ARRAY_BINDING,&vao);
    glGetIntegerv(GL_ACTIVE_TEXTURE,&unit);
    const GLenum states[]={GL_BLEND,GL_DEPTH_TEST,GL_CULL_FACE,GL_SCISSOR_TEST};
    GLboolean enabled[4];
    for(int k=0;k<4;k++) {
        enabled[k]=glIsEnabled(states[k]);
        if(enabled[k]) glDisable(states[k]);
    }
    glViewport(0,0,output.width,output.height);
    glUseProgram(id);
    glBindVertexArray(a->pattern_vao);
    glUniform3f(glGetUniformLocation(id,"iResolution"),output.width,output.height,1);
    glUniform1f(glGetUniformLocation(id,"iTime"),F(seconds));
    glUniform1f(glGetUniformLocation(id,"iTimeDelta"),F(delta));
    glUniform1f(glGetUniformLocation(id,"iFrameRate"),F(delta)>0 ? 1.f/F(delta) : 0.f);
    glUniform1i(glGetUniformLocation(id,"iFrame"),I(frame));
    glUniform4f(glGetUniformLocation(id,"iMouse"),F(mx),F(my),F(origin_x),F(origin_y));
    for(int k=0;k<4;k++) {
        glActiveTexture(GL_TEXTURE0+k);
        glGetIntegerv(GL_TEXTURE_BINDING_2D,&textures[k]);
        glBindTexture(GL_TEXTURE_2D,inputs[k].id);
        char name[32];
        snprintf(name,sizeof name,"iChannel%d",k);
        glUniform1i(glGetUniformLocation(id,name),k);
        snprintf(name,sizeof name,"iChannelResolution[%d]",k);
        glUniform3f(glGetUniformLocation(id,name),inputs[k].width,inputs[k].height,1);
    }
    // Discarded fragments are transparent, never the previous frame.
    glClearBufferfv(GL_COLOR,0,(GLfloat[]){0,0,0,0});
    glDrawArrays(GL_TRIANGLES,0,3);
    a->alpha_revision[i]++;
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,0,0);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,fbo);
    if(output.mipmaps>1) {
        glBindTexture(GL_TEXTURE_2D,output.id);
        glGenerateMipmap(GL_TEXTURE_2D);
    }
    for(int k=0;k<4;k++) {
        glActiveTexture(GL_TEXTURE0+k);
        glBindTexture(GL_TEXTURE_2D,textures[k]);
        if(enabled[k]) glEnable(states[k]);
    }
    glActiveTexture(unit);
    glBindVertexArray(vao);
    glUseProgram(program_id);
    glViewport(viewport[0],viewport[1],viewport[2],viewport[3]);
    return W_TRUE;
}

V w_tu_swatch(V handle,V target,V x,V y,V size) {
    Texture2D t=assets(handle)->textures[slot(target)][0];
    if(!t.id) return W_FALSE;
    DrawTexturePro(t,(Rectangle){0,0,t.width,t.height},(Rectangle){F(x),F(y),F(size),F(size)},
                   (Vector2){0},0,WHITE);
    return W_TRUE;
}

V w_tu_save_pattern(V handle,V target,V file) {
    Texture2D t=assets(handle)->textures[slot(target)][0];
    if(!t.id) return W_FALSE;
    Image frame=LoadImageFromTexture(t);
    bool ok=frame.data && ExportImage(frame,str(file));
    UnloadImage(frame);
    return YES(ok);
}
