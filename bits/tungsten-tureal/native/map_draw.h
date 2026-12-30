// The HUD remains in Tungsten. Preserve its original painter's order in a
// single triangle stream and reuse raylib's font metrics and glyph images.
#ifdef __APPLE__
static char *shader_source(V text);
static void *grow_buffer(void *ptr,int count,int stride);

V w_tu_map_available(void) { return YES(tu_map_available()); }
V w_tu_map_new(V handle,V source) {
    Assets *a=assets(handle);
    char *program=shader_source(source);
    if(!program) return W_FALSE;
    a->map=tu_map_new(program);
    MemFree(program);
    if(!a->map) return W_FALSE;
    for(int i=0;i<FONT_COUNT;i++) {
        Font f=fonts[i];
        int w=f.texture.width,h=f.texture.height;
        if(!w || !h) return W_FALSE;
        unsigned char *pixels=MemAlloc(w*h);
        if(!pixels) return W_FALSE;
        memset(pixels,0,w*h);
        for(int j=0;j<f.glyphCount;j++) {
            Image im=f.glyphs[j].image;
            if(!im.data) continue;
            int x0=f.recs[j].x,y0=f.recs[j].y;
            if(x0<0 || y0<0 || x0+im.width>w || y0+im.height>h) continue;
            Color *p=LoadImageColors(im);
            if(!p) { MemFree(pixels); return W_FALSE; }
            for(int y=0;y<im.height;y++) for(int x=0;x<im.width;x++)
                pixels[(y+y0)*w+x+x0]=p[y*im.width+x].a;
            UnloadImageColors(p);
        }
        bool ok=tu_map_font(a->map,i,w,h,pixels);
        MemFree(pixels);
        if(!ok) return W_FALSE;
    }
    return W_TRUE;
}

V w_tu_map_begin(V handle,V values) {
    Assets *a=assets(handle);
    if(!a->map || active_map || !w_is_array(values) || w_as_array(values)->size!=13) return W_FALSE;
    float p[13];
    for(int i=0;i<13;i++) p[i]=F(w_array_get(values,w_int(i)));
    if(p[0]<1 || p[1]<1 || p[2]<1 || p[2]>p[0] || p[5]<=0 || p[12]<=0) return W_FALSE;
    a->map_frame=(TUMapFrame){{p[3],p[4],p[5],p[8]},
        {cosf(p[6]),sinf(p[6]),cosf(p[7]),sinf(p[7])},{p[9],p[10],p[11],p[12]},{p[0],p[1],p[2],0}};
    a->ink_count=a->map_pose_count=0;
    active_map=a;
    return W_TRUE;
}
V w_tu_map_pose(V slot_id,V x,V y,V z,V scale,V yaw,V casts) {
    Assets *a=active_map;
    if(!a) return W_FALSE;
    if(a->map_pose_count==a->map_pose_limit) {
        a->map_pose_limit=a->map_pose_limit ? a->map_pose_limit*2 : 256;
        a->poses=grow_buffer(a->poses,a->map_pose_limit,sizeof *a->poses);
    }
    a->poses[a->map_pose_count++]=(TUMapPose){I(slot_id),casts==W_TRUE,F(x),F(y),F(z),F(scale),cosf(F(yaw)),sinf(F(yaw))};
    return W_TRUE;
}
static TUMapInk *map_ink(int n) {
    Assets *a=active_map;
    if(a->ink_count+n>a->ink_limit) {
        a->ink_limit=a->ink_limit ? a->ink_limit*2 : 16384;
        a->ink=grow_buffer(a->ink,a->ink_limit,sizeof *a->ink);
    }
    TUMapInk *p=a->ink+a->ink_count;
    a->ink_count+=n;
    return p;
}
static TUMapInk map_corner(float x,float y,float u,float v,int i,Color c) {
    return (TUMapInk){x,y,u,v,{c.r,c.g,c.b,c.a},i};
}
static V map_triangle(Vector2 a,Vector2 b,Vector2 c,Color color) {
    TUMapInk *p=map_ink(3);
    p[0]=map_corner(a.x,a.y,0,0,-1,color);
    p[1]=map_corner(b.x,b.y,0,0,-1,color);
    p[2]=map_corner(c.x,c.y,0,0,-1,color);
    return W_NIL;
}
static V map_rect(Rectangle r,Rectangle uv,int i,Color c) {
    TUMapInk *p=map_ink(6);
    p[0]=p[3]=map_corner(r.x,r.y,uv.x,uv.y,i,c);
    p[1]=map_corner(r.x+r.width,r.y,uv.x+uv.width,uv.y,i,c);
    p[2]=p[4]=map_corner(r.x+r.width,r.y+r.height,uv.x+uv.width,uv.y+uv.height,i,c);
    p[5]=map_corner(r.x,r.y+r.height,uv.x,uv.y+uv.height,i,c);
    return W_NIL;
}
static V map_disk(Vector2 center,float r,Color c) {
    int n=Clamp(ceilf(5*sqrtf(r)),12,96);
    Vector2 a={center.x+r,center.y};
    for(int j=1;j<=n;j++) {
        float angle=j*(2*PI/n);
        Vector2 b={center.x+r*cosf(angle),center.y+r*sinf(angle)};
        map_triangle(center,a,b,c);
        a=b;
    }
    return W_NIL;
}
static V map_line(Vector2 a,Vector2 b,float thick,Color c) {
    Vector2 d=Vector2Scale(Vector2Normalize((Vector2){a.y-b.y,b.x-a.x}),thick*.5f);
    map_triangle(Vector2Add(a,d),Vector2Subtract(a,d),Vector2Add(b,d),c);
    return map_triangle(Vector2Subtract(a,d),Vector2Subtract(b,d),Vector2Add(b,d),c);
}
static V map_text(int i,const char *text,Vector2 at,float size,float spacing,Color color) {
    Font f=fonts[i];
    float scale=size/f.baseSize,x=at.x;
    while(*text) {
        int bytes=0,cp=GetCodepointNext(text,&bytes);
        if(bytes<=0) break;
        text+=bytes;
        if(cp=='\n') { x=at.x; at.y+=size*1.5f; continue; }
        int index=GetGlyphIndex(f,cp);
        if(index<0 || index>=f.glyphCount) continue;
        Rectangle r=f.recs[index];
        GlyphInfo g=f.glyphs[index];
        if(cp!=' ' && cp!='\t') {
            float pad=f.glyphPadding;
            Rectangle dest={x+(g.offsetX-pad)*scale,at.y+(g.offsetY-pad)*scale,
                            (r.width+2*pad)*scale,(r.height+2*pad)*scale};
            Rectangle uv={(r.x-pad)/f.texture.width,(r.y-pad)/f.texture.height,
                          (r.width+2*pad)/f.texture.width,(r.height+2*pad)/f.texture.height};
            map_rect(dest,uv,i,color);
        }
        x+=(g.advanceX ? g.advanceX : r.width)*scale+spacing;
    }
    return W_NIL;
}

V w_tu_map_finish(void) {
    Assets *a=active_map;
    if(!a) return W_NIL;
    active_map=NULL;
    rlDrawRenderBatchActive();
    TUMapStats s={0};
    const void *pixels=tu_map_draw(a->map,a->map_frame,a->poses,a->map_pose_count,a->ink,a->ink_count,!context,&s);
    if(!pixels) return W_NIL;
    if(pixels!=a->map) {
        int w=a->map_frame.extent[0],h=a->map_frame.extent[1];
        if(a->traced.width!=w || a->traced.height!=h) {
            if(a->traced.id) UnloadTexture(a->traced);
            a->traced=LoadTextureFromImage((Image){(void *)pixels,w,h,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8});
        } else UpdateTexture(a->traced,pixels);
        DrawTexture(a->traced,0,0,WHITE);
    }
    V r=w_array_new_empty();
    w_array_push(r,w_float(s.ms));
    w_array_push(r,w_int(s.triangles));
    w_array_push(r,w_int(s.samples));
    w_array_push(r,w_int(s.uploads));
    w_array_push(r,YES(s.cached));
    w_array_push(r,YES(s.direct));
    return r;
}
#else
V w_tu_map_available(void) { return W_FALSE; }
V w_tu_map_new(V h,V s) { return W_FALSE; }
V w_tu_map_begin(V h,V values) { return W_FALSE; }
V w_tu_map_pose(V id,V x,V y,V z,V scale,V yaw,V casts) { return W_FALSE; }
V w_tu_map_finish(void) { return W_NIL; }
#endif
