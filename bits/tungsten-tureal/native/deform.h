// Two column-major matrices per placement, up to one 16 KiB uniform
// block per draw. Older shader directories can still run the single path.
enum { VELOCITY_LIMIT = 128 };
typedef struct { float16 current, previous; } VelocityPair;

static Shader paired_velocity(char *vertex,const char *fragment) {
    char *flag=strstr(vertex,"// #define TUREAL_VELOCITY_PAIRS");
    if(!flag) return (Shader){0};
    flag[0]=flag[1]=' ';
    Shader program=link_material(vertex,fragment);
    flag[0]=flag[1]='/';
    if(!valid_program(program)) return (Shader){0};
    GLuint block=glGetUniformBlockIndex(program.id,"VelocityPairs");
    GLint size=0;
    if(block!=GL_INVALID_INDEX)
        glGetActiveUniformBlockiv(program.id,block,GL_UNIFORM_BLOCK_DATA_SIZE,&size);
    if(size!=VELOCITY_LIMIT*sizeof(VelocityPair)) {
        UnloadShader(program);
        return (Shader){0};
    }
    glUniformBlockBinding(program.id,block,0);
    return program;
}

// Compile the material as a unit. A bad edit in any required variant must leave
// the live shaders, parameters, bounds and motion history untouched.
V w_tu_deform(V handle,V id,V world,V color,V shadowFS,V motionVS,V motionFS,V padding) {
    Assets *a=assets(handle);
    int i=slot(id);
    float margin=F(padding);
    if(i<3 || i>=122 || !isfinite(margin) || margin<0) return W_FALSE;
    char *v=shader_source(world), *f=shader_source(color), *z=shader_source(shadowFS);
    char *mv=shader_source(motionVS), *mf=shader_source(motionFS);
    Shader surface={0};
    Deformation next={.controls=a->deformation[i].controls,.margin=margin};
    if(v && f && z && mv && mf) {
        surface=link_material(v,f);
        if(valid_program(surface)) next.shadow=link_material(v,z);
        if(valid_program(next.shadow)) next.velocity=link_material(mv,mf);
        if(valid_program(next.velocity)) next.paired_velocity=paired_velocity(mv,mf);
    }
    MemFree(v);
    MemFree(f);
    MemFree(z);
    MemFree(mv);
    MemFree(mf);
    if(!valid_program(next.velocity)) {
        if(valid_program(surface)) UnloadShader(surface);
        if(valid_program(next.shadow)) UnloadShader(next.shadow);
        return W_FALSE;
    }
    next.depth=draw_uniforms(next.shadow);
    next.revision=++a->revision;
    install_shader(a,i,surface);
    a->deformation[i]=next;
    return W_TRUE;
}

V w_tu_controls(V handle,V id,V x,V y,V z,V w) {
    Deformation *d=&assets(handle)->deformation[slot(id)];
    Vector4 controls={F(x),F(y),F(z),F(w)};
    if(!d->revision || !isfinite(controls.x) || !isfinite(controls.y) ||
       !isfinite(controls.z) || !isfinite(controls.w)) return W_FALSE;
    d->controls=controls;
    return W_TRUE;
}

V w_tu_deform_time(V handle,V time) {
    assets(handle)->deformTime=F(time);
    return W_NIL;
}

static BoundingBox deformed_bounds(BoundingBox b,float radius) {
    if(radius>0) {
        Vector3 pad={radius,radius,radius};
        b.min=Vector3Subtract(b.min,pad);
        b.max=Vector3Add(b.max,pad);
    }
    return b;
}
