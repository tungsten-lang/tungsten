// GPU coverage is scene-owned. The material vertex stage stores each vertex
// in a texture atlas, so neither positions nor occupancy cross back to
// the host during rendering. Readback is reserved for explicit inspection.
static void release_coverage(AirCoverage *g) {
    if(g->samples) glDeleteTextures(1,&g->samples);
    glDeleteTextures(2,g->extra);
    if(g->packed_links) glDeleteTextures(1,&g->packed_links);
    if(g->mask) glDeleteTextures(1,&g->mask);
    if(g->framebuffer) glDeleteFramebuffers(1,&g->framebuffer);
    if(g->vao) glDeleteVertexArrays(1,&g->vao);
    if(g->resolve) glDeleteProgram(g->resolve);
    if(g->standard) glDeleteProgram(g->standard);
    if(g->raster) glDeleteProgram(g->raster);
    if(g->points) glDeleteShader(g->points);
    if(g->pose_fbo) glDeleteFramebuffers(1,&g->pose_fbo);
    glDeleteTextures(3,g->pose);
    if(g->triangles) glDeleteVertexArrays(1,&g->triangles);
    *g=(AirCoverage){0};
}

static GLuint air_stage(GLenum type,const char *src) {
    GLuint id=glCreateShader(type);
    if(!id) return 0;
    glShaderSource(id,1,&src,NULL);
    glCompileShader(id);
    GLint ok=0;
    glGetShaderiv(id,GL_COMPILE_STATUS,&ok);
    if(ok) return id;
    char log[2048]={0};
    glGetShaderInfoLog(id,sizeof log,NULL,log);
    TraceLog(LOG_WARNING,"Air coverage shader: %s",log);
    glDeleteShader(id);
    return 0;
}

static GLuint air_link(GLuint vs,GLuint fs) {
    if(!vs || !fs) return 0;
    GLuint id=glCreateProgram();
    if(!id) return 0;
    glAttachShader(id,vs);
    glAttachShader(id,fs);
    glBindAttribLocation(id,RL_DEFAULT_SHADER_ATTRIB_LOCATION_POSITION,"vertexPosition");
    glBindAttribLocation(id,RL_DEFAULT_SHADER_ATTRIB_LOCATION_TEXCOORD,"vertexTexCoord");
    glBindAttribLocation(id,RL_DEFAULT_SHADER_ATTRIB_LOCATION_NORMAL,"vertexNormal");
    glBindAttribLocation(id,RL_DEFAULT_SHADER_ATTRIB_LOCATION_COLOR,"vertexColor");
    glBindAttribLocation(id,RL_DEFAULT_SHADER_ATTRIB_LOCATION_TANGENT,"vertexTangent");
    glLinkProgram(id);
    glDetachShader(id,vs);
    glDetachShader(id,fs);
    GLint ok=0;
    glGetProgramiv(id,GL_LINK_STATUS,&ok);
    if(ok) return id;
    char log[2048]={0};
    glGetProgramInfoLog(id,sizeof log,NULL,log);
    TraceLog(LOG_WARNING,"Air coverage program: %s",log);
    glDeleteProgram(id);
    return 0;
}

static GLuint air_material(AirCoverage *g,V source) {
    char *text=shader_source(source);
    if(!text) return 0;
    bool temporary=false;
    GLuint vs=compile_stage(GL_VERTEX_SHADER,text,&temporary);
    MemFree(text);
    GLuint id=air_link(vs,g->points);
    if(temporary && vs) rlUnloadShader(vs);
    return id;
}

static GLuint air_image(GLenum format,int w,int h,GLenum layout,GLenum type) {
    GLuint id=0;
    glGenTextures(1,&id);
    if(!id) return 0;
    glBindTexture(GL_TEXTURE_2D,id);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glTexImage2D(GL_TEXTURE_2D,0,format,w,h,0,layout,type,NULL);
    GLint size=0;
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_WIDTH,&size);
    if(size==w) return id;
    glDeleteTextures(1,&id);
    return 0;
}

V w_tu_coverage_init(V handle,V vertex,V pose,V raster,V fragment,V resolve) {
    AirCoverage *g=&assets(handle)->coverage;
    if(g->resolve) return W_TRUE;
    char *ps=shader_source(pose),*vs_text=shader_source(raster),*fs=shader_source(fragment),*rs=shader_source(resolve);
    if(ps && vs_text && fs && rs) {
        GLuint vs=air_stage(GL_VERTEX_SHADER,vs_text),frag=air_stage(GL_FRAGMENT_SHADER,fs);
        g->raster=air_link(vs,frag);
        if(vs) glDeleteShader(vs);
        if(frag) glDeleteShader(frag);
        g->points=air_stage(GL_FRAGMENT_SHADER,ps);
        g->standard=air_material(g,vertex);
        GLuint full=air_stage(GL_VERTEX_SHADER,"#version 330\nvoid main(){gl_Position=vec4(4.*vec2(gl_VertexID&1,gl_VertexID>>1)-1.,0.,1.);}");
        GLuint merge=air_stage(GL_FRAGMENT_SHADER,rs);
        g->resolve=air_link(full,merge);
        if(full) glDeleteShader(full);
        if(merge) glDeleteShader(merge);
    }
    MemFree(vs_text); MemFree(ps); MemFree(fs); MemFree(rs);
    GLint old=0;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&old);
    glGenFramebuffers(1,&g->framebuffer);
    glGenVertexArrays(1,&g->vao);
    g->samples=air_image(GL_RGBA8,2048,1024,GL_RGBA,GL_UNSIGNED_BYTE);
    if(g->samples) {
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
    }
    g->mask=air_image(GL_RGB16UI,512,256,GL_RGB_INTEGER,GL_UNSIGNED_SHORT);
    glGenFramebuffers(1,&g->pose_fbo);
    glGenVertexArrays(1,&g->triangles);
    GLint previous;
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING,&previous);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,g->pose_fbo);
    GLenum colors[3]={GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1,GL_COLOR_ATTACHMENT2};
    for(int k=0;k<3;k++) {
        g->pose[k]=air_image(GL_RGBA32F,256,256,GL_RGBA,GL_FLOAT);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,colors[k],GL_TEXTURE_2D,g->pose[k],0);
    }
    glDrawBuffers(3,colors);
    bool ok=glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,previous);
    glBindTexture(GL_TEXTURE_2D,old);
    if(ok && g->standard && g->resolve && g->framebuffer && g->vao && g->samples && g->mask &&
       g->pose_fbo && g->triangles && g->raster) return W_TRUE;
    release_coverage(g);
    return W_FALSE;
}

static const GLenum air_caps[]={GL_BLEND,GL_CULL_FACE,GL_DEPTH_TEST,GL_SCISSOR_TEST,GL_DITHER};
static void restore_coverage(AirCoverage *g) {
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,g->previous_fbo);
    glViewport(g->viewport[0],g->viewport[1],g->viewport[2],g->viewport[3]);
    glBlendEquationSeparate(g->rgb,g->alpha);
    glBlendFuncSeparate(g->factors[0],g->factors[1],g->factors[2],g->factors[3]);
    for(int k=0;k<5;k++) {
        if(g->enabled[k]) glEnable(air_caps[k]); else glDisable(air_caps[k]);
    }
    for(int k=0;k<4;k++) {
        glActiveTexture(GL_TEXTURE0+k);
        glBindTexture(GL_TEXTURE_2D,g->textures[k]);
    }
    glActiveTexture(g->active);
    glUseProgram(g->program);
    glBindVertexArray(g->array);
    glBindBuffer(GL_ARRAY_BUFFER,g->buffer);
}

V w_tu_coverage_begin(V handle,V mask,V colored) {
    Assets *a=assets(handle);
    AirCoverage *g=&a->coverage;
    unsigned size=0;
    const unsigned char *bits=mask==W_NIL ? NULL : tex_bytes(mask,&size);
    if(!g->resolve || !a->air_links.id || (mask!=W_NIL && (!bits || size!=AIR_MASK_BYTES))) return W_FALSE;
    rlDrawRenderBatchActive();
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING,&g->previous_fbo);
    glGetIntegerv(GL_VIEWPORT,g->viewport);
    glGetIntegerv(GL_CURRENT_PROGRAM,&g->program);
    glGetIntegerv(GL_VERTEX_ARRAY_BINDING,&g->array);
    glGetIntegerv(GL_ARRAY_BUFFER_BINDING,&g->buffer);
    glGetIntegerv(GL_ACTIVE_TEXTURE,&g->active);
    glGetIntegerv(GL_BLEND_EQUATION_RGB,&g->rgb);
    glGetIntegerv(GL_BLEND_EQUATION_ALPHA,&g->alpha);
    glGetIntegerv(GL_BLEND_SRC_RGB,g->factors);
    glGetIntegerv(GL_BLEND_DST_RGB,g->factors+1);
    glGetIntegerv(GL_BLEND_SRC_ALPHA,g->factors+2);
    glGetIntegerv(GL_BLEND_DST_ALPHA,g->factors+3);
    for(int k=0;k<5;k++) {
        g->enabled[k]=glIsEnabled(air_caps[k]);
        if(k) glDisable(air_caps[k]);
    }
    for(int k=3;k>=0;k--) {
        glActiveTexture(GL_TEXTURE0+k);
        glGetIntegerv(GL_TEXTURE_BINDING_2D,&g->textures[k]);
    }
    if(bits) {
        glBindTexture(GL_TEXTURE_2D,g->mask);
        glTexSubImage2D(GL_TEXTURE_2D,0,0,0,512,256,GL_RGB_INTEGER,GL_UNSIGNED_SHORT,bits);
        g->uploads++;
    }
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,g->framebuffer);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,g->samples,0);
    g->colored=colored==W_TRUE;
    if(g->colored && !g->packed_links)
        g->packed_links=air_image(GL_RGBA32F,512,256,GL_RGBA,GL_FLOAT);
    for(int k=0;k<2;k++) {
        if(g->colored && !g->extra[k]) {
            g->extra[k]=air_image(GL_RGBA8,2048,1024,GL_RGBA,GL_UNSIGNED_BYTE);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        }
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT1+k,GL_TEXTURE_2D,
                               g->colored ? g->extra[k] : 0,0);
    }
    GLenum outputs[]={GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1,GL_COLOR_ATTACHMENT2};
    glDrawBuffers(g->colored ? 3 : 1,outputs);
    if((g->colored && (!g->packed_links || !g->extra[0] || !g->extra[1])) ||
       glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE) {
        restore_coverage(g);
        return W_FALSE;
    }
    glViewport(0,0,2048,1024);
    glEnable(GL_BLEND);
    // Each channel is blocked fraction B. B' = a + (1-a)*B
    // multiplies transmission across layers and unions binary samples.
    glBlendEquation(GL_FUNC_ADD);
    glBlendFunc(GL_ONE,GL_ONE_MINUS_SRC_COLOR);
    g->fractional=false;
    for(int k=0;k<(g->colored ? 3 : 1);k++)
        glClearBufferfv(GL_COLOR,k,(GLfloat[]){0,0,0,0});
    glUseProgram(g->raster);
    const char *names[]={"positions","points","normals"};
    for(int k=0;k<3;k++) {
        glActiveTexture(GL_TEXTURE1+k);
        glBindTexture(GL_TEXTURE_2D,g->pose[k]);
        glUniform1i(glGetUniformLocation(g->raster,names[k]),1+k);
    }
    glActiveTexture(GL_TEXTURE0);
    return W_TRUE;
}

// The procedural default is a .2 cutoff. A retained untextured opaque
// mesh can use the existing static bake. Imported materials resolve per
// primitive on the GPU unless the caller explicitly forces opaque.
V w_tu_air_needs_mask(V handle,V id,V imported,V mode,V tex) {
    Assets *a=assets(handle);
    int i=I(id);
    if(I(mode)==MASK || (I(mode)<0 && (imported==W_TRUE || I(tex)>=0))) return W_TRUE;
    if(imported==W_TRUE) return W_FALSE;
    return YES(i<0 || i>=a->count || !a->batches[i].mesh.vertices ||
               (I(mode)<0 && a->batches[i].min_alpha<51));
}
V w_tu_alpha_revision(V handle,V id) { return w_int(assets(handle)->alpha_revision[slot(id)]); }
V w_tu_model_revision(V handle,V id) { return w_int(assets(handle)->model_revision[slot(id)]); }
V w_tu_air_draws(V handle) { return w_int(assets(handle)->coverage.draws); }
V w_tu_air_uploads(V handle) { return w_int(assets(handle)->coverage.uploads); }

// Keep the three placement attachments at a fixed 3 MiB. The mesh uses
// 16-bit indices. Long unindexed draws split on triangle boundaries.
enum { AIR_VERTICES=65536 };
static bool stream_coverage(AirCoverage *g,Mesh mesh,GLuint p,int copies) {
    int size=mesh.vertexCount;
    if(mesh.indices && size>AIR_VERTICES) size=AIR_VERTICES;
    int batch=size>AIR_VERTICES ? AIR_VERTICES-1 : size;
    GLint elements=0;
    if(mesh.indices) {
        glBindVertexArray(mesh.vaoId);
        glGetIntegerv(GL_ELEMENT_ARRAY_BUFFER_BINDING,&elements);
        if(!elements) return false;
    }
    for(int start=0;start<size;start+=batch) {
        int n=size-start<batch ? size-start : batch;
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER,g->pose_fbo);
        glViewport(0,0,256,256);
        glDisable(GL_BLEND);
        glBindVertexArray(mesh.vaoId);
        glUniform2i(glGetUniformLocation(p,"airRange"),start,n);
        glDrawArraysInstanced(GL_POINTS,start,n,copies);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER,g->framebuffer);
        glViewport(0,0,2048,1024);
        glEnable(GL_BLEND);
        glUseProgram(g->raster);
        glBindVertexArray(g->triangles);
        if(elements) {
            glBindBuffer(GL_ARRAY_BUFFER,elements);
            glVertexAttribIPointer(0,3,GL_UNSIGNED_SHORT,0,NULL);
            glVertexAttribDivisor(0,1);
            glEnableVertexAttribArray(0);
        } else glDisableVertexAttribArray(0);
        glUniform1i(glGetUniformLocation(g->raster,"indexed"),elements!=0);
        glUniform1i(glGetUniformLocation(g->raster,"vertexCount"),n);
        glDrawArraysInstanced(GL_TRIANGLES,0,24*copies,elements ? mesh.triangleCount : n/3);
        glUseProgram(p);
        g->draws++;
    }
    return true;
}

V w_tu_cover_air(V handle,V group,V id,V imported,V x,V y,V z,V scale,V yaw,
                 V palette,V shader,V source,V time,V flags,V tex,V mode,V cutoff,V tile,V strength,V opacity,V optics) {
    Assets *a=assets(handle);
    AirCoverage *g=&a->coverage;
    bool model=imported==W_TRUE;
    int i=model ? slot(id) : I(id);
    if(!model && (i<0 || i>=a->count || a->batches[i].pages || a->batches[i].packed)) return W_FALSE;
    Geometry *geo=model ? a->models+i : NULL;
    Model *m=model ? &geo->model : NULL;
    if(model && m->meshCount<1) return W_FALSE;
    Instances *placements=I(group)<0 ? NULL : instance_group(a,group);
    Matrix parent=transform(x,y,z,scale,yaw);
    Palette pose;
    if(palette!=W_NIL && !read_palette(&pose,palette)) return W_FALSE;
    Deformation *d=a->deformation+slot(shader);
    if(d->revision && !d->air_program) d->air_program=air_material(g,source);
    GLuint p=d->revision ? d->air_program : g->standard;
    if(!p) return W_FALSE;
    bool replace=I(flags)&256;
    bool gltf=model && geo->layers && !replace;
    int count=placements ? placements->count : 1;
    Matrix single,*matrices=placements ? placements->visible : &single;
    for(int k=0;k<count;k++) {
        Matrix world=placements ? instance_world(placements,k,parent) : parent;
        matrices[k]=model ? MatrixMultiply(m->transform,world) : world;
    }
    // This pass can precede the first view. Its batching is independent
    // of the last color or shadow pass and the camera's visible set.
    int first=count>1 && count<=AIR_VERTICES ? instance_range(a,matrices,count) : -1;
    glUseProgram(g->raster);
    glUniform4fv(glGetUniformLocation(g->raster,"airRegion"),1,&a->air_region.x);
    glUniform1i(glGetUniformLocation(g->raster,"texture0"),0);
    glUseProgram(p);

    glUniform1f(glGetUniformLocation(p,"time"),F(time));
    glUniform4fv(glGetUniformLocation(p,"deformation"),1,&d->controls.x);
    glUniform1i(glGetUniformLocation(p,"mapFlags"),I(flags));
    for(int j=0;j<(model ? m->meshCount : 1);j++) {
        Mesh mesh=model ? m->meshes[j] : a->batches[i].mesh;
        Skin *skin=model ? (geo->skins ? geo->skins[j] : NULL) : a->batches[i].skin;
        bool skinned=skin && palette!=W_NIL;
        if(!mesh.vaoId || (skinned && pose.count<skin->count)) return W_FALSE;
        int mat=model ? m->meshMaterial[j] : 0;
        MaterialMap map=(model ? m->materials[mat] : base).maps[MATERIAL_MAP_ALBEDO];
        Layer layer=gltf ? geo->layers[mat] : (Layer){.mode=MASK,.cutoff=.2f};
        int kind=I(mode)<0 ? layer.mode : I(mode);
        if(kind==ADDITIVE || (kind==BLEND && (opacity==W_NIL || F(opacity)<=0))) continue;
        float alpha=gltf ? layer.color.w : replace ? 1.f : map.color.a/255.f;
        float threshold=kind==OPAQUE ? -1.f : I(mode)<0 ? layer.cutoff : F(cutoff);
        Texture2D t=I(tex)<0 ? (Texture2D){0} : a->textures[slot(tex)][0];
        if(!t.id && !replace) t=map.texture;
        bool textured=t.id && t.id!=rlGetTextureIdDefault();
        glBindTexture(GL_TEXTURE_2D,textured ? t.id : rlGetTextureIdDefault());
        glUseProgram(g->raster);
        glUniform4f(glGetUniformLocation(g->raster,"layer"),threshold,alpha,F(tile),Clamp(F(strength),0,1));
        glUniform1f(glGetUniformLocation(g->raster,"opacityScale"),kind==BLEND ? Clamp(F(opacity),0,1) : -1.f);
        Vector3 dye=kind==BLEND ? glass_filter(optics) : (Vector3){0};
        glUniform3fv(glGetUniformLocation(g->raster,"logFilter"),1,&dye.x);
        g->fractional|=kind==BLEND;
        glUniform1i(glGetUniformLocation(g->raster,"mapFlags"),I(flags)|(textured ? 1 : 0));
        glUseProgram(p);
        glUniform1i(glGetUniformLocation(p,"useSkin"),skinned);
        if(skinned) glUniform4fv(glGetUniformLocation(p,"jointRows[0]"),3*pose.count,pose.joint[0].row);
        glBindVertexArray(mesh.vaoId);
        bool grouped=first>=0 && mesh.vertexCount>0 && mesh.vertexCount<=AIR_VERTICES;
        glUniform1i(glGetUniformLocation(p,"useInstances"),grouped);
        if(grouped) {
            int limit=AIR_VERTICES/mesh.vertexCount;
            for(int k=0;k<count;k+=limit) {
                glBindVertexArray(mesh.vaoId);
                glBindBuffer(GL_ARRAY_BUFFER,a->instance_stream->buffer);
                for(int col=0;col<4;col++) {
                    glVertexAttribPointer(9+col,4,GL_FLOAT,GL_FALSE,sizeof(float16),
                        (void *)(uintptr_t)((first+k)*sizeof(float16)+16*col));
                    glVertexAttribDivisor(9+col,1);
                    glEnableVertexAttribArray(9+col);
                }
                if(!stream_coverage(g,mesh,p,count-k<limit ? count-k : limit)) return W_FALSE;
            }
        } else for(int k=0;k<count;k++) {
            float16 matrix=MatrixToFloatV(matrices[k]);
            glUniformMatrix4fv(glGetUniformLocation(p,"matModel"),1,GL_FALSE,matrix.v);
            if(!stream_coverage(g,mesh,p,1)) return W_FALSE;
        }
    }
    return W_TRUE;
}

V w_tu_coverage_end(V handle) {
    Assets *a=assets(handle);
    AirCoverage *g=&a->coverage;
    glDisable(GL_BLEND);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,a->air_links.id,0);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT1,GL_TEXTURE_2D,g->colored ? g->packed_links : 0,0);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT2,GL_TEXTURE_2D,0,0);
    GLenum outputs[]={GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1};
    glDrawBuffers(g->colored ? 2 : 1,outputs);
    bool ok=glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    if(ok) {
        glViewport(0,0,512,256);
        glUseProgram(g->resolve);
        glBindVertexArray(g->vao);
        glBindTexture(GL_TEXTURE_2D,g->samples);
        glUniform1i(glGetUniformLocation(g->resolve,"hits"),0);
        glUniform1i(glGetUniformLocation(g->resolve,"fractional"),g->fractional);
        glUniform1i(glGetUniformLocation(g->resolve,"colored"),g->colored);
        for(int k=0;k<2;k++) {
            glActiveTexture(GL_TEXTURE2+k);
            glBindTexture(GL_TEXTURE_2D,g->colored ? g->extra[k] : g->samples);
            glUniform1i(glGetUniformLocation(g->resolve,k ? "blue" : "green"),2+k);
        }
        glActiveTexture(GL_TEXTURE1);
        glBindTexture(GL_TEXTURE_2D,g->mask);
        glUniform1i(glGetUniformLocation(g->resolve,"baked"),1);
        glDrawArrays(GL_TRIANGLES,0,3);
        a->diagonal_dirty=true;
        a->world_field=0;
    }
    restore_coverage(g);
    return YES(ok);
}

V w_tu_air_blocked(V handle) {
    Assets *a=assets(handle);
    Image img=LoadImageFromTexture(a->air_links);
    if(!img.data) return w_int(-1);
    int blocked=0;
    const unsigned char *rgba=img.data;
    for(int i=0;i<AIR_CELLS;i++) for(int j=0;j<3;j++) blocked+=rgba[4*i+j]<255;
    UnloadImage(img);
    return w_int(blocked);
}
