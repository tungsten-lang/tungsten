// Filter the active cut independently for the sun, each reflection and
// the main camera. Keep physical slot order, including coincident skirts.
static int visible_pages(PageBuffer *t,int row,Matrix world,bool culling,float margin) {
    Matrix clip=MatrixMultiply(world,passVP);
    const PageCut *cut=t->cuts+row;
    int triangles=0;
    t->visible=0;
    for(int k=0;k<cut->count;k++) {
        int i=t->selection[cut->start+k];
        PageSlot *page=t->slots+i;
        if(culling && outside_clip(deformed_bounds(page->bounds,margin),clip)) continue;
        int j=t->visible++;
        t->ids[j]=i;
        t->bases[j]=page->base;
        if(t->bytes) {
            t->sizes[j]=3*page->triangles;
            t->offsets[j]=(const void *)(uintptr_t)(36*(page->base+page->vertices));
        }
        triangles+=page->triangles;
    }
    return triangles;
}

static int page_ranges(PageBuffer *t,int count,const int *ids,const GLsizei *sizes,const void **offsets,const GLint *bases) {
    if(t->cache) {
        t->cache->sources+=count;
        if(!t->separate && t->cache->enabled) {
            if(draw_index_list(t,count,ids)) return 1;
            t->cache->fallbacks++;
        }
        t->cache->ranges+=count;
    }
    if(t->separate) {
        for(int i=0;i<count;i++)
            glDrawElementsBaseVertex(GL_TRIANGLES,sizes[i],GL_UNSIGNED_SHORT,offsets[i],bases[i]);
        return count;
    }
    glMultiDrawElementsBaseVertex(GL_TRIANGLES,sizes,GL_UNSIGNED_SHORT,offsets,count,bases);
    return 1;
}

// The common submit path has resolved the shader and material. Bind the
// same map slots and matrices as DrawMesh, once for all visible pages or cells.
static void bind_ranges(Material mat,Matrix world,bool depth) {
    Shader s=mat.shader;
    Matrix view=rlGetMatrixModelview(),projection=rlGetMatrixProjection();
    Matrix mvp=MatrixMultiply(MatrixMultiply(world,view),projection);
    Vector4 color=ColorNormalize(mat.maps[MATERIAL_MAP_ALBEDO].color);
    rlEnableShader(s.id);
    rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_MODEL],world);
    rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_VIEW],view);
    rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_PROJECTION],projection);
    rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_MVP],mvp);
    if(s.locs[SHADER_LOC_MATRIX_NORMAL]>=0)
        rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_NORMAL],MatrixTranspose(MatrixInvert(world)));
    rlSetUniform(s.locs[SHADER_LOC_COLOR_DIFFUSE],&color,RL_SHADER_UNIFORM_VEC4,1);
    int last=depth ? MATERIAL_MAP_ALBEDO : MATERIAL_MAP_BRDF;
    for(int i=0;i<=last;i++) {
        if(i>MATERIAL_MAP_HEIGHT && i!=MATERIAL_MAP_BRDF) continue;
        int sampler=s.locs[SHADER_LOC_MAP_ALBEDO+i];
        if(sampler<0 || !mat.maps[i].texture.id) continue;
        rlActiveTextureSlot(i);
        rlEnableTexture(mat.maps[i].texture.id);
        rlSetUniform(sampler,&i,RL_SHADER_UNIFORM_INT,1);
    }
}

static void unbind_ranges(Shader s,bool depth) {
    int last=depth ? MATERIAL_MAP_ALBEDO : MATERIAL_MAP_BRDF;
    rlDisableVertexArray();
    for(int i=0;i<=last;i++) {
        if(i>MATERIAL_MAP_HEIGHT && i!=MATERIAL_MAP_BRDF) continue;
        if(s.locs[SHADER_LOC_MAP_ALBEDO+i]<0) continue;
        rlActiveTextureSlot(i);
        rlDisableTexture();
    }
    rlActiveTextureSlot(0);
    rlDisableShader();
}

static int draw_pages(PageBuffer *t,Material mat,Matrix world,bool depth,int detailLoc,Vector2 detail) {
    bind_ranges(mat,world,depth);
    rlEnableVertexArray(t->vao);
    int calls;
    if(t->colors && detailLoc>=0) {
        // Diagnostic colors use the existing material's per-page uniform.
        calls=t->visible;
        if(t->cache) {
            t->cache->sources+=calls;
            t->cache->ranges+=calls;
        }
        for(int i=0;i<calls;i++) {
            detail.y=(t->slots[t->ids[i]].tint-1)/101.f;
            rlSetUniform(detailLoc,&detail,RL_SHADER_UNIFORM_VEC2,1);
            glDrawElementsBaseVertex(GL_TRIANGLES,t->sizes[i],GL_UNSIGNED_SHORT,t->offsets[i],t->bases[i]);
        }
    } else calls=page_ranges(t,t->visible,t->ids,t->sizes,t->offsets,t->bases);
    unbind_ranges(mat.shader,depth);
    return calls;
}
