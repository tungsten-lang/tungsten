// One render thread and one GL context own these immutable shader objects.
// Link a fresh program for each material so neither uniforms nor locations
// are shared. Programs detach both stages before any subsequent eviction.
enum { STAGES_PER_TYPE = 16, MAX_STAGE_BYTES = 64*1024 };
typedef struct {
    char *source;
    size_t length;
    GLuint id;
    uint64_t touched;
} CompiledStage;

static struct {
    CompiledStage vertex[STAGES_PER_TYPE], fragment[STAGES_PER_TYPE];
    uint64_t clock, hits, compiled, links, evicted;
} stages;

static void retire_stage(CompiledStage *s) {
    if(s->id) rlUnloadShader(s->id);
    MemFree(s->source);
    *s=(CompiledStage){0};
}

V w_tu_clear_stages(void) {
    for(int i=0;i<STAGES_PER_TYPE;i++) {
        retire_stage(&stages.vertex[i]);
        retire_stage(&stages.fragment[i]);
    }
    memset(&stages,0,sizeof stages);
    return W_NIL;
}

V w_tu_stage_counts(void) {
    int resident=0,bytes=0;
    for(int i=0;i<STAGES_PER_TYPE;i++) {
        resident+=(stages.vertex[i].id!=0)+(stages.fragment[i].id!=0);
        bytes+=stages.vertex[i].length+stages.fragment[i].length;
    }
    V info=w_array_new_empty();
    w_array_push(info,w_int(resident));
    w_array_push(info,w_int(bytes));
    w_array_push(info,w_int(stages.hits));
    w_array_push(info,w_int(stages.compiled));
    w_array_push(info,w_int(stages.links));
    w_array_push(info,w_int(stages.evicted));
    return info;
}

// A fragment lookup cannot evict the vertex needed for the pending link.
// Oversize sources and entries we cannot retain live only until that link.
static GLuint compile_stage(GLenum type,const char *source,bool *temporary) {
    CompiledStage *pool=type==GL_VERTEX_SHADER ? stages.vertex : stages.fragment;
    CompiledStage *victim=pool;
    size_t size=strlen(source)+1;
    uint64_t stamp=++stages.clock;
    for(int i=0;i<STAGES_PER_TYPE;i++) {
        CompiledStage *s=&pool[i];
        if(size==s->length && !memcmp(source,s->source,size)) {
            s->touched=stamp;
            stages.hits++;
            return s->id;
        }
        if(s->touched<victim->touched) victim=s;
    }
    GLuint id=rlLoadShader(source,type);
    if(!id) return 0;
    stages.compiled++;
    char *copy=size<=MAX_STAGE_BYTES ? MemAlloc(size) : NULL;
    if(!copy) {
        *temporary=true;
        return id;
    }
    memcpy(copy,source,size);
    if(victim->id) {
        stages.evicted++;
        retire_stage(victim);
    }
    *victim=(CompiledStage){copy,size,id,stamp};
    return id;
}

// rlLoadShaderProgramEx binds standard raylib attributes but returns only
// the GL name. Rebuild the standard location table for DrawMesh and rlgl.
static Shader material_program(GLuint id) {
    static const char *const attrs[RL_MAX_SHADER_LOCATIONS]={
        [SHADER_LOC_VERTEX_POSITION]="vertexPosition",
        [SHADER_LOC_VERTEX_TEXCOORD01]="vertexTexCoord",
        [SHADER_LOC_VERTEX_TEXCOORD02]="vertexTexCoord2",
        [SHADER_LOC_VERTEX_NORMAL]="vertexNormal",
        [SHADER_LOC_VERTEX_TANGENT]="vertexTangent",
        [SHADER_LOC_VERTEX_COLOR]="vertexColor",
        [SHADER_LOC_VERTEX_BONEIDS]="vertexBoneIndices",
        [SHADER_LOC_VERTEX_BONEWEIGHTS]="vertexBoneWeights",
        [SHADER_LOC_VERTEX_INSTANCETRANSFORM]="instanceTransform"
    };
    static const char *const uniforms[RL_MAX_SHADER_LOCATIONS]={
        [SHADER_LOC_MATRIX_MVP]="mvp", [SHADER_LOC_MATRIX_MODEL]="matModel",
        [SHADER_LOC_MATRIX_VIEW]="matView", [SHADER_LOC_MATRIX_PROJECTION]="matProjection",
        [SHADER_LOC_MATRIX_NORMAL]="matNormal", [SHADER_LOC_MATRIX_BONETRANSFORMS]="boneMatrices",
        [SHADER_LOC_COLOR_DIFFUSE]="colDiffuse", [SHADER_LOC_MAP_ALBEDO]="texture0",
        [SHADER_LOC_MAP_METALNESS]="texture1", [SHADER_LOC_MAP_NORMAL]="texture2"
    };
    Shader program={.id=id,.locs=MemAlloc(RL_MAX_SHADER_LOCATIONS*sizeof(int))};
    if(!program.locs) {
        rlUnloadShaderProgram(id);
        return (Shader){0};
    }
    for(int i=0;i<RL_MAX_SHADER_LOCATIONS;i++) {
        program.locs[i]=attrs[i] ? glGetAttribLocation(id,attrs[i]) :
            uniforms[i] ? glGetUniformLocation(id,uniforms[i]) : -1;
    }
    return program;
}

static Shader link_material(const char *vertex,const char *fragment) {
    // Screen passes use raylib's internal default vertex shader.
    if(!vertex) return LoadShaderFromMemory(NULL,fragment);
    bool free_vs=false,free_fs=false;
    GLuint vs=compile_stage(GL_VERTEX_SHADER,vertex,&free_vs);
    if(!vs) return (Shader){0};
    GLuint fs=compile_stage(GL_FRAGMENT_SHADER,fragment,&free_fs);
    GLuint id=fs ? rlLoadShaderProgramEx(vs,fs) : 0;
    if(id) {
        glDetachShader(id,vs);
        glDetachShader(id,fs);
        stages.links++;
    }
    if(free_vs) rlUnloadShader(vs);
    if(free_fs) rlUnloadShader(fs);
    return id ? material_program(id) : (Shader){0};
}
