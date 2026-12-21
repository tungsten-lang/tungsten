// The raster projection controls derivatives and depth. The tighter
// clip matrix only controls CPU visibility for this part of the ring.
static void select_view(Assets *a) {
    SurfaceView *view=a->slice_view;
    rlViewport(view->u,view->t,VOXELS,VOXELS);
    if(a->volume.partial || a->volume.anchored)
        rlScissor(view->u+view->x,view->t+view->y,view->w,view->h);
    if(!a->slice_program.id) rlSetMatrixProjection(view->projection);
}

static void end_surface_draw(Assets *a) {
    Shader shader=a->slice_program;
    if(!shader.id) return;
    rlDisableVertexArray();
    for(int i=0;i<=MATERIAL_MAP_BRDF;i++) {
        if(i>MATERIAL_MAP_HEIGHT && i!=MATERIAL_MAP_BRDF) continue;
        if(shader.locs[SHADER_LOC_MAP_ALBEDO+i]<0) continue;
        rlActiveTextureSlot(i);
        rlDisableTexture();
    }
    rlActiveTextureSlot(0);
    rlDisableShader();
    rlEnableBackfaceCulling();
    a->slice_program=(Shader){0};
}

// Work outside the grid can be rejected once per mesh. Expand the
// horizontal bounds by the full height of the box for the shear in
// both projections, plus one cell for the slice and clip tolerances.
static bool outside_grid(const DrawCommand *cmd,Vector4 grid) {
    if(!cmd->culling || cmd->model || cmd->group>=0) return false;
    BoundingBox b=cmd->bounds;
    Matrix m=cmd->parent;
    Vector3 c=Vector3Transform(Vector3Scale(Vector3Add(b.min,b.max),.5f),m);
    Vector3 r=Vector3Scale(Vector3Subtract(b.max,b.min),.5f);
    float dy=r.x*fabsf(m.m1)+r.y*fabsf(m.m5)+r.z*fabsf(m.m9);
    if(c.y+dy<grid.y-grid.w || c.y-dy>grid.y+(SLICES+1)*grid.w) return true;
    float dx=r.x*fabsf(m.m0)+r.y*fabsf(m.m4)+r.z*fabsf(m.m8)+2*dy+grid.w;
    float dz=r.x*fabsf(m.m2)+r.y*fabsf(m.m6)+r.z*fabsf(m.m10)+2*dy+grid.w;
    return c.x+dx<grid.x || c.x-dx>grid.x+VOXELS*grid.w ||
           c.z+dz<grid.z || c.z-dz>grid.z+VOXELS*grid.w;
}

// Distinct layers and strips write disjoint pixels. Within each pixel
// the positive projection must still finish before the negative one,
// and coincident surfaces must still draw in original scene order.
V w_tu_surface_flush(V handle) {
    Assets *a=assets(handle);
    Volume *v=&a->volume;
    int64_t count=0;
    if(v->grouped) {
        for(int side=1;side>=-1;side-=2) {
            v->slice=side;
            for(int j=0;j<a->command_count;j++) {
                DrawCommand *cmd=&a->commands[j];
                if(cmd->primitive.uniforms->side<0 || outside_grid(cmd,v->region)) continue;
                for(int k=0;k<v->view_count;k++) {
                    SurfaceView *view=v->views+k;
                    if(view->side!=side) continue;
                    a->slice_view=view;
                    passVP=view->clip;
                    count+=draw_command(a,cmd,NULL,0);
                }
                end_surface_draw(a);
            }
        }
        a->slice_view=NULL;
    }
    return w_int(count);
}
