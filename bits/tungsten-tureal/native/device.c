// C ABI for raylib's by-value structs. Scene construction, transforms,
// input policy, lighting configuration and simulation live in Tungsten.
#if defined(__linux__) && !defined(_XOPEN_SOURCE)
#define _XOPEN_SOURCE 700  // POSIX.1-2008 O_CLOEXEC in the page reader
#endif
#include "runtime.h"
#include <raylib.h>
#include <raymath.h>
#include <rlgl.h>
#include <math.h>
#include <string.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "offscreen.h"
#include "metal_rt.h"
#ifdef __APPLE__
#include <mach/mach_time.h>
#endif
#if defined(__linux__)
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#endif

extern double w_num_to_f64(WValue);
typedef WValue V;
// ccall passes literal machine integers raw and dynamic numbers boxed.
// Device coordinates and slot IDs fit in 32 bits in either representation.
static double number(V x) {
    return (x >> 48 == 0 || x >> 48 == 0xffff) ? (double)(int64_t)x : w_num_to_f64(x);
}
#define F(x) ((float)number(x))
#define I(x) ((int)number(x))
#define C(x) GetColor((unsigned)w_as_int(x))
#define YES(x) ((x) ? W_TRUE : W_FALSE)
#define P(x,y,z) (Vector3){F(x),F(y),F(z)}
#define XY(x,y) (Vector2){F(x),F(y)}

static const char *str(V value) {
    static char pool[4][4096];
    static int slot;
    char small[6], *s = pool[slot++ & 3];
    const char *bytes;
    size_t n;
    w_str_data(value, small, &bytes, &n);
    if (n >= sizeof(pool[0]) || memchr(bytes,0,n)) {
        w_raise(w_string("Invalid device string"));
        return "";
    }
    memcpy(s, bytes, n);
    s[n] = 0;
    return s;
}

enum { TARGETS = 21, SLOTS = 128, CHANNELS = MATERIAL_MAP_EMISSION + 1, LIGHTS = 12 };
static int slot(V v) {
    int i = I(v);
    if (i < 0 || i >= SLOTS) { w_raise(w_string("Invalid resource slot")); return 0; }
    return i;
}

static Camera3D camera;
static RenderTexture2D shadow;
static bool shadow_rgb;
// Every scene draws into this one directional map. A replacement or
// another scene's clear invalidates every outstanding reuse token.
static int64_t sun_serial;
V w_tu_sun_serial(void) { return w_int(sun_serial); }
static Matrix lightVP, passVP;
static bool sun_scissor;
enum { FONT_COUNT = 4 };
static Font fonts[FONT_COUNT];
#include "sound.h"
#include "skin.h"
#include "shader_stages.h"

// A scene owns its GPU objects. Handles are monotonic so an old node cannot
// alias a new scene after release. Compiled stages belong to the GL context.
// A contiguous group of triangles in a procedural vertex buffer.
typedef struct {
    BoundingBox bounds;
    int first, end, cell;
    bool wind, retained;
    unsigned char min_alpha;
    int shared;
} Segment;
// Lives with the scene, so a batch can release its copy even when
// replaced by a page buffer or when the slot table has grown.
typedef struct { int64_t bytes,limit,mapped; } MirrorPool;
typedef struct {
    int64_t writes, bytes, skipped, resized;
    bool reference;
} PatchStats;
typedef struct PageBuffer PageBuffer;
static void free_pages(PageBuffer *pages);
typedef struct {
    Mesh mesh;
    PageBuffer *pages;
    BoundingBox bounds;
    Skin *skin;
    Segment *segments;
    unsigned char *mirror;
    MirrorPool *pool;
    unsigned int sun_vao,sun_ebo;
    bool packed;
    int segment_count;
    bool wind;
    unsigned char min_alpha;
    uint64_t trace_version;
} Batch;

#include "sun_indices.h"
static void release_mirror(Batch *batch) {
    if(!batch->mirror) return;
    batch->pool->bytes-=(int64_t)batch->mesh.vertexCount*36;
    MemFree(batch->mirror);
    batch->mirror=NULL;
    batch->pool=NULL;
}

static void release_batch_mesh(Batch *batch) {
    release_sun_indices(batch);
    release_mirror(batch);
    batch->trace_version=0;
    batch->packed=false;
    if(batch->pages) free_pages(batch->pages);
    else if(batch->mesh.vertexCount) UnloadMesh(batch->mesh);
    batch->pages=NULL;
}
typedef struct {
    Matrix *local, *visible;
    int count, capacity;
    float hitY;
    Matrix pose;
    bool posed;
} Instances;
enum { OPAQUE, MASK, BLEND, ADDITIVE };
typedef struct {
    int mode;
    bool two_sided;
    float cutoff, normal_scale, occlusion;
    Vector4 color;
    Vector2 mr;
    Vector3 emission;
} Layer;

typedef struct {
    Model model;
    // Only complete, immutable material map sets can be shared. Each
    // model retains its own material arrays, factors, layers and meshes.
    int *map_owners;
    BoundingBox bounds;
    Vector3 *centers;
    Layer *layers;
    Skin **skins;
} Geometry;

// Resolved once per successful link, including hot reloads.
typedef struct {
    int side,time,skin,joints,instances,detail,flags,coverage,color,double_sided;
    int opacity,mr,emission,origin,radius,deformation,sun_disk,layer_scale,absorption,peel,slab,optical_vp,peel_tex,shift,ray_tree;
} DrawUniforms;

typedef struct {
    Shader shadow,velocity,paired_velocity;
    GLuint air_program;
    DrawUniforms depth;
    Vector4 controls;
    float margin;
    uint64_t revision;
} Deformation;

static void release_deformation(Deformation *d) {
    if(d->air_program) glDeleteProgram(d->air_program);
    if(d->shadow.id) UnloadShader(d->shadow);
    if(d->velocity.id) UnloadShader(d->velocity);
    if(d->paired_velocity.id) UnloadShader(d->paired_velocity);
    *d=(Deformation){0};
}

typedef struct {
    Mesh *mesh;
    PageBuffer *pages;
    Material *material;
    Shader shader;
    const DrawUniforms *uniforms;
    Texture2D *textures;
    Vector2 detail;
    float opacity;
    Vector3 absorption;
    Vector2 slab;
    int palette,deformer;
    int flags;
    Layer layer;
    int ranges;
    bool reuse,keep_instancing;
} Primitive;

// A run ends at a change of view, program, transform or draw path.
// One-sided procedural meshes can reuse the binding between draws.
typedef struct {
    Shader shader;
    Matrix world;
    unsigned int maps[CHANNELS];
    bool depth;
} CellRun;

typedef struct {
    Shader shader;
    int time,flags,origin,radius;
} SolidDepth;

// Full-detail lighting passes use the same placements and materials for
// every face or slice. Keep only native data for the duration of one pass.
typedef struct {
    Primitive primitive;
    Matrix parent;
    BoundingBox bounds;
    int slot, group, palette, surface, mode, motion_id, cut;
    float cutoff;
    bool model, depth, culling, two_sided;
} DrawCommand;

typedef struct {
    Primitive draw;
    Matrix world;
    float distance;
    int order;
    BoundingBox bounds;
} Transparent;

typedef struct {
    GLuint program,vao,draw,composite,depth[2],light,pass,behind;
    GLuint moments;
    GLint source[7],weighted_loc,inverse,cube_size,origin,low,high;
    int width,height,layers;
    int64_t pixels,copied;
    bool enabled,crop,weighted,room,wide;
} Glass;
static void release_glass(Glass *g);

typedef struct {
    RenderTexture2D sample;
    GLuint tint,energy,focus,receive,rays,apply;
    Matrix vp;
    Vector3 origin,axis,power;
    Vector4 cone;
    float tolerance;
    bool active;
} Caustic;
static void free_caustic(Caustic *c);
typedef struct RayIndex RayIndex;
static void free_rays(RayIndex *r);
static GLuint ray_map(RayIndex *r);
static void bind_rays(RayIndex *r,Shader shader);

// Each of the two entering strips can wrap over both axes on each layer.
enum { VOXELS=96, SLICES=24, COLUMNS=6, REGION_SLOTS=3, MAX_VIEWS=SLICES*2*4*2 };
typedef struct {
    Matrix projection,clip;
    int u,t,x,y,w,h,side;
} SurfaceView;
typedef struct {
    RenderTexture2D ring, paths;
    Texture2D normal, emission;
} RegionSlot;

typedef struct {
    RegionSlot regions[REGION_SLOTS];
    RenderTexture2D surfaces, radiance, probes, paths;
    Texture2D normal, emission, green, blue;
    RenderTexture2D spare, prior_paths;
    Texture2D spare_normal, spare_emission;
    Shader scroll, viewer;
    int offset_x,offset_z;
    SurfaceView *views;
    int view_count, material_binds;
    bool grouped, anchored, cell_culling, specialize;
    int specialized;
    Vector4 region;
    float gain, slice;
    bool partial, extended, reuse_paths, cell_visibility;
} Volume;
static void release_volume(Volume *v);

typedef struct {
    RenderTexture2D target;
    Vector3 eye, low, high;
    bool capturing, ready, enabled;
} Reflection;
static void release_reflection(Reflection *r);

typedef struct Motion Motion;
typedef struct InstanceStream InstanceStream;
typedef struct PageReader PageReader;
// Replay the most recent resolve for inspection without advancing the
// jitter, transforms, or alternating history surfaces.
typedef struct {
    int output,input,motion,rebuild,reactive,layered;
    float feedback;
    Matrix inverse,last;
    Vector4 eye,last_eye;
    Vector2 jitter;
} TemporalFrame;
static void close_readers(PageReader *reader);
static void release_motion(Motion *motion);
typedef struct {
    GLuint samples,mask,framebuffer,vao,resolve,raster,standard,points,pose_fbo,pose[3],triangles;
    GLint previous_fbo,viewport[4],program,array,active,textures[4],rgb,alpha,buffer,factors[4];
    GLuint extra[2],packed_links;
    bool fractional,colored;
    GLboolean enabled[5];
    int64_t draws,uploads;
} AirCoverage;
static void release_coverage(AirCoverage *g);
typedef struct Assets {
    void *hardware;
#ifdef __APPLE__
    void *map;
    TUMapInk *ink;
    TUMapPose *poses;
    TUMapFrame map_frame;
    int ink_count,ink_limit,map_pose_count,map_pose_limit;
#endif
    uint64_t trace_frame;
    Texture2D traced;
    TUTraceStats trace_stats;
    int handle;
    Shader shaders[SLOTS];
    DrawUniforms uniforms[SLOTS];
    Deformation deformation[SLOTS];
    uint64_t revision;
    Vector4 localOrigin;
    float localRadius,deformTime;
    RenderTexture2D targets[TARGETS];
    Shader air_inject,air_scan,air_transport;
    Shader world_air,rgb_air,air_slice;
    bool rgb_shadows,local_rgb;
    Texture2D air_links;
    AirCoverage coverage;
    int64_t alpha_revision[SLOTS],model_revision[SLOTS];
    bool diagonal_dirty;
    unsigned char *air_pixels;
    int air_blocked;
    Vector4 air_region;
    int world_field;
    int indirect_air;
    // Idle raster surfaces in least-recently-used order. Never archive
    // the full-size temporal history or share attachments across scenes.
    struct { RenderTexture2D target; int slot; } idle[20];
    int idle_count, target_hits, target_allocations;
    int64_t idle_bytes, idle_limit;
    bool watch_blends, has_blends, velocity_blank;
    Motion *motion;
    PageReader *readers;
    Shader temporal,upscale,flow_view,loupe,lamp_panorama;
    float target_aspect;
    Matrix stableVP, previousVP;
    TemporalFrame resolved;
    Vector4 eyeDepth, previousDepth;
    Vector2 jitter,rasterJitter;
    Volume volume;
    SurfaceView *slice_view;
    Shader slice_program;
    SolidDepth sun_program,local_program;
    const SolidDepth *solid_depth;
    int solid_calls,shared_corners;
    bool local_sphere;
    float shadow_seconds,local_reach;
    Vector2 sun_disk;
    // Stock segmented material, with maps (0) or vertex colors only (1).
    Shader surface_program[2];
    DrawUniforms surface_uniforms[2];
    Shader camera_program;
    DrawUniforms camera_uniforms;
    bool solid_camera;
    Vector4 subjects[2];
    Matrix coverage_view;
    int64_t solid_draws, solid_triangles;
    Reflection reflection;
    Texture2D textures[SLOTS][CHANNELS], pending[CHANNELS];
    GLuint pattern_fbo,pattern_vao;
    Geometry models[SLOTS], staged;
    Vector4 sources[LIGHTS], directions[LIGHTS], intensities[LIGHTS];
    Texture2D light_grid;
    Vector4 light_bounds;
    int fixed_count;
    float lamp_widths[256+LIGHTS];
    RenderTexture2D local_map, local_base;
    int local_layout[3];
    Vector2 local_disk;
    Transparent *transparent;
    bool air_layers;
    Glass glass;
    Caustic caustic[4];
    RayIndex *rays;
    Matrix layer_view,layer_projection;
    int queued, queue_capacity;
    Instances *groups;
    int group_capacity;
    int calls;
    int placements[8];
    bool instancing;
    int instance_capacity;
    InstanceStream *instance_stream;
    PatchStats patch;
    Batch *batches;
    int count;
    Mesh draft;
    int capacity, segment;
    Segment *draft_segments;
    int segment_count,segment_capacity,retained_slot;
    int64_t copied_triangles;
    MirrorPool mirrors;
    bool segment_culling,clear_all,view_cells;
    CellRun run;
    int reused;
    unsigned char *trace;
    int trace_size, trace_bit;
    const void **offsets;
    int *ranges;
    int range_capacity;
    DrawCommand *commands;
    int command_count,command_capacity;
    bool recording;
    Influence weight, *weights;
    bool weighted;
    int weight_capacity;
    Palette *palettes;
    int pose_count,pose_capacity;
    float *pick_buffer;
    float single_hit;
    int pick_capacity;
    struct Assets *next;
} Assets;
static V replay_draws(Assets *a);
static Assets *banks;
static int serial;

static Assets *assets(V handle) {
    for (Assets *a=banks; a; a=a->next)
        if (a->handle==I(handle)) return a;
    w_raise(w_string("Scene has been released"));
    return NULL;
}

V w_tu_scene(void) {
    Assets *a=MemAlloc(sizeof *a);
    if(!a) { w_raise(w_string("Cannot allocate scene")); return W_NIL; }
    *a=(Assets){.handle=++serial,.next=banks,.mirrors={.limit=INT64_MAX},.instance_capacity=8192};
    banks=a;
    return w_int(a->handle);
}

static void clear_maps(Texture2D *maps) {
    for(int j=0;j<CHANNELS;j++)
        if(maps[j].id) UnloadTexture(maps[j]);
    memset(maps,0,sizeof(Texture2D)*CHANNELS);
}

// raylib frees the model's arrays but leaves the textures to the caller.
// An imported texture can occur on more than one material.
static void release_model(Model model) {
    for(int i=0;i<model.materialCount;i++) {
        for(int j=0;j<=MATERIAL_MAP_HEIGHT;j++) {
            Texture2D t=model.materials[i].maps[j].texture;
            if(!t.id || t.id==rlGetTextureIdDefault()) continue;
            for(int k=i;k<model.materialCount;k++)
                for(int h=0;h<=MATERIAL_MAP_HEIGHT;h++)
                    if(model.materials[k].maps[h].texture.id==t.id)
                        model.materials[k].maps[h].texture.id=0;
            UnloadTexture(t);
        }
    }
    UnloadModel(model);
}

static void clear_geometry(Geometry *g) {
    if(g->skins) {
        for(int i=0;i<g->model.meshCount;i++) free_skin(g->skins[i]);
        MemFree(g->skins);
    }
    if(g->model.meshCount) {
        if(g->map_owners && --*g->map_owners>0) UnloadModel(g->model);
        else {
            MemFree(g->map_owners);
            release_model(g->model);
        }
    }
    MemFree(g->centers);
    MemFree(g->layers);
    *g=(Geometry){0};
}

static void release_depth_programs(Assets *a) {
    if(a->sun_program.shader.id) UnloadShader(a->sun_program.shader);
    if(a->local_program.shader.id) UnloadShader(a->local_program.shader);
    a->sun_program=a->local_program=(SolidDepth){0};
    a->solid_depth=NULL;
}

static void release_surface_programs(Assets *a) {
    if(a->camera_program.id) UnloadShader(a->camera_program);
    a->camera_program=(Shader){0};
    a->solid_camera=false;
    memset(a->subjects,0,sizeof a->subjects);
    for(int i=0;i<2;i++) {
        if(a->surface_program[i].id) UnloadShader(a->surface_program[i]);
        a->surface_program[i]=(Shader){0};
    }
}

static void release_instance_stream(Assets *a);

static Assets *active_map;
V w_tu_release(V handle) {
    Assets *a=assets(handle);
#ifdef __APPLE__
    tu_metal_close(a->hardware);
    if(active_map==a) active_map=NULL;
    tu_map_close(a->map);
    MemFree(a->ink);
    MemFree(a->poses);
    if(a->traced.id) UnloadTexture(a->traced);
#endif
    Assets **link=&banks;
    while(*link!=a) link=&(*link)->next;
    *link=a->next;
    for(int i=0;i<a->group_capacity;i++) {
        MemFree(a->groups[i].local);
        MemFree(a->groups[i].visible);
    }
    MemFree(a->groups);
    if(a->pattern_fbo) glDeleteFramebuffers(1,&a->pattern_fbo);
    if(a->pattern_vao) glDeleteVertexArrays(1,&a->pattern_vao);
    if(a->light_grid.id) UnloadTexture(a->light_grid);
    if(a->local_map.id) UnloadRenderTexture(a->local_map);
    if(a->local_base.id) UnloadRenderTexture(a->local_base);
    release_volume(&a->volume);
    release_depth_programs(a);
    release_surface_programs(a);
    release_reflection(&a->reflection);
    if(a->temporal.id) UnloadShader(a->temporal);
    if(a->flow_view.id) UnloadShader(a->flow_view);
    if(a->loupe.id) UnloadShader(a->loupe);
    if(a->lamp_panorama.id) UnloadShader(a->lamp_panorama);
    if(a->upscale.id) UnloadShader(a->upscale);
    release_motion(a->motion);
    close_readers(a->readers);
    if(a->air_inject.id) UnloadShader(a->air_inject);
    if(a->air_scan.id) UnloadShader(a->air_scan);
    if(a->air_transport.id) UnloadShader(a->air_transport);
    if(a->world_air.id) UnloadShader(a->world_air);
    if(a->rgb_air.id) UnloadShader(a->rgb_air);
    if(a->air_slice.id) UnloadShader(a->air_slice);
    if(a->air_links.id) UnloadTexture(a->air_links);
    release_coverage(&a->coverage);
    for(int i=0;i<4;i++) free_caustic(&a->caustic[i]);
    free_rays(a->rays);
    release_glass(&a->glass);
    MemFree(a->air_pixels);
    for(int i=0;i<TARGETS;i++) if(a->targets[i].id) UnloadRenderTexture(a->targets[i]);
    for(int i=0;i<a->idle_count;i++) UnloadRenderTexture(a->idle[i].target);
    for(int i=0;i<SLOTS;i++) {
        release_deformation(&a->deformation[i]);
        clear_geometry(&a->models[i]);
        clear_maps(a->textures[i]);
        if(a->shaders[i].id) UnloadShader(a->shaders[i]);
    }
    clear_maps(a->pending);
    clear_geometry(&a->staged);
    MemFree(a->transparent);
    MemFree(a->draft_segments);
    MemFree(a->ranges);
    MemFree(a->offsets);
    MemFree(a->trace);
    MemFree(a->commands);
    for(int i=0;i<a->count;i++) {
        MemFree(a->batches[i].segments);
        free_skin(a->batches[i].skin);
        release_batch_mesh(&a->batches[i]);
    }
    MemFree(a->pick_buffer);
    MemFree(a->palettes);
    MemFree(a->weights);
    MemFree(a->draft.vertices);
    MemFree(a->draft.normals);
    MemFree(a->draft.texcoords);
    MemFree(a->draft.colors);
    MemFree(a->batches);
    release_instance_stream(a);
    MemFree(a);
    return W_NIL;
}
static Material base;
static unsigned int empty_cube;
// Wall milliseconds. EndDrawing includes input polling and any driver
// back pressure at swap. Only macOS has a separate sleep interval.
static double flush_ms, throttle_ms, present_ms, settle_ms, swap_ms, last_swap;
V w_tu_swap_tail_ms(void) { return w_float(present_ms+settle_ms); }
V w_tu_swap_interval_ms(void) { return w_float(swap_ms); }
V w_tu_flush_ms(void) { return w_float(flush_ms); }
V w_tu_throttle_ms(void) { return w_float(throttle_ms); }
V w_tu_present_ms(void) { return w_float(present_ms); }
static int backlog=-1;
static double end_time, interval_ms;
V w_tu_backlog(void) { return w_int(backlog); }
V w_tu_interval_ms(void) { return w_float(interval_ms); }
static void frame_boundary(double now) {
    interval_ms=end_time>0 ? (now-end_time)*1000 : 0;
    end_time=now;
}

#ifdef __APPLE__
// Record a marker after the last draw of each frame. A marker measures
// rendering completion, not display scanout. The swap submits late frames.
enum { MARKERS=8 };
static GLsync markers[MARKERS];
static int head, pending;
static void retire_marker(void) {
    glDeleteSync(markers[head]);
    head=(head+1)%MARKERS;
    pending--;
}
// Never request a flush or a wait when checking these markers. If the
// oldest is still outstanding at capacity, report a saturated count.
static void sample_queue(bool flushed) {
    double start=GetTime();
    if(!flushed) rlDrawRenderBatchActive();
    GLsync mark=glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE,0);
    bool valid=mark!=NULL;
    while(pending) {
        GLenum status=glClientWaitSync(markers[head],0,0);
        if(status==GL_TIMEOUT_EXPIRED) break;
        if(status==GL_WAIT_FAILED) valid=false;
        retire_marker();
    }
    if(valid) backlog=pending;
    if(mark) {
        if(pending==MARKERS) retire_marker();
        markers[(head+pending)%MARKERS]=mark;
        pending++;
    }
    flush_ms+=(GetTime()-start)*1000;
}
// macOS may defer a long sleep by a fraction of its duration. Leave a
// shorter final wait, and pace to absolute deadlines so small wake-up
// errors do not accumulate. Never spin or catch up after a long stall.
static uint64_t frame_period, frame_deadline, swap_lead, finish_deadline;
#include "metal_deadline.h"
static bool split_pacing,adaptive_swap,metal_playback,reserve_swap;
static bool paced_trace(void) { return metal_playback && adaptive_swap && reserve_swap; }
// Absorb recent driver latency inside the 60 Hz period. Move the
// request earlier quickly on misses, ease it back as the tail clears.
// The cap leaves at least 10 ms for drawing and bounds phase changes.
static void observe_swap(double ms) {
    if(!adaptive_swap || metal_playback) return;
    double old=(double)swap_lead/frame_period;
    double wanted=fmin(.39,fmax(1./12.,(ms+.55)*.060));
    double rate=wanted>old ? .48 : .018;
    swap_lead=llround(frame_period*(old+rate*(wanted-old)));
}
static bool pace_window(void) {
    uint64_t now=mach_absolute_time();
    bool film=tu_metal_pending();
    if(paced_trace() && !film) frame_deadline=metal_finish(now,frame_deadline,frame_period);
    if(!frame_deadline || now>frame_deadline+frame_period/8) {
        frame_deadline=now+frame_period;
        return false;
    }
    // Pipelined Metal has already finished the prior trace. Give the
    // GL compositor a constant slot and use the remaining slack *after*
    // polling. An isolated slow swap must not shift the next request.
    uint64_t lead=metal_playback && adaptive_swap ? frame_period*3/8 : swap_lead;
    if(film) lead=frame_period/32;
    uint64_t request=frame_deadline-lead;
    bool early=now<request;
    if(early) {
        // Submit the last batch before sleeping. EndDrawing will swap
        // and poll input immediately before the next simulation step.
        double start=GetTime();
        if(!film) {
            rlDrawRenderBatchActive();
            glFlush();
        }
        double flushed=GetTime();
        flush_ms=(flushed-start)*1000;
        now=mach_absolute_time();
        for(int i=0;i<6 && now<request;i++) {
            uint64_t left=request-now;
            if(left<frame_period/80) break;
            mach_wait_until(request-left/2);
            now=mach_absolute_time();
        }
        if(now<request) mach_wait_until(request);
        throttle_ms=(GetTime()-flushed)*1000;
    }
    // A blocked driver flush or a late wake can consume a deadline
    // after the first check. Avoid a burst of catch-up swaps.
    now=mach_absolute_time();
    if(film) frame_deadline=metal_drawable_finish(now,frame_deadline);
    else if(paced_trace()) {
        // A driver flush can itself consume the reserve.
        uint64_t target=metal_finish(now,frame_deadline,frame_period);
        frame_deadline=target ? target : now;
    } else if(now>frame_deadline+frame_period/8) frame_deadline=now;
    if(split_pacing) finish_deadline=frame_deadline;
    frame_deadline+=frame_period;
    return early;
}
#endif

static V open_window(V title, V w, V h, V hidden, bool metal) {
    SetTraceLogLevel(LOG_WARNING);
    end_time=interval_ms=flush_ms=throttle_ms=present_ms=0;
    settle_ms=swap_ms=last_swap=0;
    backlog=-1;
#ifdef __APPLE__
    if(hidden==W_TRUE && !getenv("TUREAL_WINDOWED_CAPTURE")) {
        if(!open_canvas(I(w),I(h))) return W_FALSE;
    } else
#endif
    {
        // Metal shades every pixel before the GL compositor draws its
        // full-screen triangle. Multisampling that triangle adds a resolve
        // at swap without antialiasing the scene inside the texture.
        SetConfigFlags((metal ? 0 : FLAG_MSAA_4X_HINT) | FLAG_WINDOW_RESIZABLE | (hidden == W_TRUE ? FLAG_WINDOW_HIDDEN : 0));
        InitWindow(I(w), I(h), str(title));
        if (!IsWindowReady()) return W_FALSE;
#ifdef __APPLE__
        // The Cocoa backend can clamp the initial window to the desktop's
        // point dimensions. A hidden benchmark must obey its pixel request.
        if(metal) {
            // SetWindowSize takes points. Measure the actual pixel ratio:
            // GetWindowScaleDPI can return 1 for an unscaled Retina window.
            int width=I(w),height=I(h);
            for(int i=0;i<3 && (GetRenderWidth()!=I(w) || GetRenderHeight()!=I(h));i++) {
                SetWindowSize(width,height);
                PollInputEvents();
                int rw=GetRenderWidth(),rh=GetRenderHeight();
                if((rw==I(w) && rh==I(h)) || rw<=0 || rh<=0) break;
                width=lround(fmax(1.0,(double)width*I(w)/rw));
                height=lround(fmax(1.0,(double)height*I(h)/rh));
            }
            GLint view[4];
            glGetIntegerv(GL_VIEWPORT,view);
            if(hidden==W_TRUE && (GetScreenWidth()!=I(w) || GetScreenHeight()!=I(h) ||
               GetRenderWidth()!=I(w) || GetRenderHeight()!=I(h) || view[2]!=I(w) || view[3]!=I(h))) {
                fprintf(stderr,"Tureal: requested %dx%d, got %dx%d (drawable %dx%d)\n",
                    I(w),I(h),GetScreenWidth(),GetScreenHeight(),GetRenderWidth(),GetRenderHeight());
                CloseWindow();
                return W_FALSE;
            }
        }
#endif
        SetExitKey(KEY_NULL);
        if(hidden!=W_TRUE) SetWindowMinSize(1024,680);
#ifdef __APPLE__
        mach_timebase_info_data_t base_time;
        mach_timebase_info(&base_time);
        frame_period=llround(1e9*base_time.denom/base_time.numer/60.);
        frame_deadline=finish_deadline=0;
        reserve_swap=getenv("TUREAL_078_PACING")==NULL;
        split_pacing=getenv("TUREAL_LEGACY_PACING")==NULL;
        adaptive_swap=split_pacing && getenv("TUREAL_FIXED_SWAP")==NULL;
        swap_lead=split_pacing ? frame_period/12 : 0;
        SetTargetFPS(0);
#else
        SetTargetFPS(60);
#endif
    }
    base = LoadMaterialDefault();
    // An active cube sampler must have a complete texture even in a pass
    // that never samples it. Do not bind the cube being written.
    Color blank[6]={0};
    empty_cube=rlLoadTextureCubemap(blank,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8,1);
    shadow_rgb=false;
    shadow = LoadRenderTexture(2048,2048);
    if (!IsRenderTextureValid(shadow)) return W_FALSE;
    return W_TRUE;
}

V w_tu_open(V title,V w,V h,V hidden) {
    return open_window(title,w,h,hidden,false);
}

V w_tu_open_metal(V title,V w,V h,V hidden) {
    return open_window(title,w,h,hidden,true);
}

V w_tu_close(void) {
    while (banks) w_tu_release(w_int(banks->handle));
    w_tu_clear_stages();
    w_tu_audio_close();
    for (int i=0;i<FONT_COUNT;i++) if (fonts[i].texture.id) UnloadFont(fonts[i]);
    memset(fonts,0,sizeof fonts);
    UnloadMaterial(base);
    rlUnloadTexture(empty_cube);
    empty_cube=0;
    UnloadRenderTexture(shadow);
#ifdef __APPLE__
    if(context) { close_canvas(); return W_NIL; }
    tu_metal_hide();
    tu_metal_pacing(false);
    while(pending) retire_marker();
#endif
    CloseWindow();
    return W_NIL;
}

V w_tu_font(V id,V path,V px) {
    int i=slot(id);
    if (i>=FONT_COUNT) return W_FALSE;
    if(fonts[i].texture.id) UnloadFont(fonts[i]);
    fonts[i]=FileExists(str(path)) ? LoadFontEx(str(path),I(px),NULL,0) : GetFontDefault();
    SetTextureFilter(fonts[i].texture,TEXTURE_FILTER_BILINEAR);
    return YES(IsFontValid(fonts[i]));
}
V w_tu_quit(void) { return YES(IsWindowReady() && WindowShouldClose()); }
V w_tu_width(void) {
#ifdef __APPLE__
    if(context) return w_int(canvas.texture.width);
#endif
    return w_int(GetScreenWidth());
}
V w_tu_height(void) {
#ifdef __APPLE__
    if(context) return w_int(canvas.texture.height);
#endif
    return w_int(GetScreenHeight());
}
V w_tu_mouse_x(void) { return w_int(GetMouseX()); }
V w_tu_mouse_y(void) { return w_int(GetMouseY()); }
// Use raylib's mapped gamepad layout on every platform. Keep the chosen
// slot until disconnect so a second controller cannot finish a drag.
V w_tu_gamepad(V preferred) {
    if(!IsWindowFocused()) return W_NIL;
    int device=I(preferred);
    if(device<0 || device>=4 || !IsGamepadAvailable(device)) {
        for(device=0;device<4;device++) if(IsGamepadAvailable(device)) break;
        if(device==4) return W_NIL;
    }
    int mask=0;
    for(int k=GAMEPAD_BUTTON_LEFT_FACE_UP;k<=GAMEPAD_BUTTON_RIGHT_THUMB;k++) {
        if(IsGamepadButtonDown(device,k)) mask|=1<<k;
    }
    V result=w_array_new_empty();
    w_array_push(result,w_int(device));
    w_array_push(result,w_int(mask));
    for(int k=GAMEPAD_AXIS_LEFT_X;k<=GAMEPAD_AXIS_RIGHT_Y;k++)
        w_array_push(result,w_float(GetGamepadAxisMovement(device,k)));
    return result;
}
V w_tu_desktop_input(void) {
    Vector2 delta=GetMouseDelta();
    return YES(delta.x!=0 || delta.y!=0 || GetMouseWheelMove()!=0 ||
        IsMouseButtonDown(0) || IsMouseButtonDown(1) || GetKeyPressed()!=0);
}
V w_tu_cursor_hidden(V hide) {
    if(hide==W_TRUE) HideCursor();
    else ShowCursor();
    return W_NIL;
}
V w_tu_wheel(void) { return w_float(GetMouseWheelMove()); }
// Profiling clock. This excludes time asleep in the driver or waiting
// for another thread. It does not measure GPU execution.
V w_tu_thread_time(void) {
    struct timespec t;
    if(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t)) return W_NIL;
    return w_float(t.tv_sec+t.tv_nsec*1e-9);
}
V w_tu_time(void) {
#ifdef __APPLE__
    if(context) return w_float(monotonic()-epoch);
#endif
    return w_float(GetTime());
}
// Diagnostic only. Include queued GPU work in the preceding interval.
V w_tu_fence_time(void) {
    rlDrawRenderBatchActive();
    glFinish();
    return w_tu_time();
}
V w_tu_dt(void) { return w_float(GetFrameTime()); }
V w_tu_key(V k) { return YES(IsKeyPressed(I(k))); }
V w_tu_down(V k) { return YES(IsKeyDown(I(k))); }
V w_tu_click(V k) { return YES(IsMouseButtonPressed(I(k))); }
V w_tu_held(V k) { return YES(IsMouseButtonDown(I(k))); }
V w_tu_drop(void) {
    if(!IsFileDropped()) return W_NIL;
    FilePathList files=LoadDroppedFiles();
    V path=files.count ? w_string(files.paths[0]) : W_NIL;
    UnloadDroppedFiles(files);
    return path;
}
V w_tu_full(void) { ToggleBorderlessWindowed(); return W_NIL; }
static uint64_t drawing_frame;
V w_tu_begin(V color) {
    drawing_frame++;
#ifdef __APPLE__
    metal_playback=false;
    if(context) BeginTextureMode(canvas);
    else
#endif
    BeginDrawing();
    ClearBackground(C(color));
    return W_NIL;
}
// Only the ray-traced view uses this entry. Opaque full-window output
// covers the background in both the drawable and fallback paths.
V w_tu_begin_film(void) {
#ifdef __APPLE__
    if(!context) {
        drawing_frame++;
        metal_playback=false;
        BeginDrawing();
        tu_metal_film(true);
        return W_NIL;
    }
#endif
    return w_tu_begin(w_int(0x020912ff));
}
V w_tu_direct(void) {
#ifdef __APPLE__
    return YES(tu_metal_pending());
#else
    return W_FALSE;
#endif
}
static double last_wait=-1;
V w_tu_last_wait(void) { return w_float(last_wait); }
V w_tu_end(void) {
    flush_ms=throttle_ms=present_ms=0;
    backlog=-1;
#ifdef __APPLE__
    if(context) {
        EndTextureMode();
        double start=monotonic();
        glFinish();
        double done=monotonic();
        last_wait=(done-start)*1000;
        frame_boundary(done);
        return W_NIL;
    }
    finish_deadline=0;
    tu_metal_pacing(metal_playback);
    bool direct=tu_metal_pending();
    bool flushed=pace_window();
    if(direct) backlog=0;
    else sample_queue(flushed);
#endif
    last_wait=-1;
    double start=GetTime();
#ifdef __APPLE__
    tu_metal_present();
    if(direct) PollInputEvents();
    else
#endif
    EndDrawing();
    double done=GetTime();
    present_ms=(done-start)*1000;
    swap_ms=last_swap>0 ? (done-last_swap)*1000 : 0;
    last_swap=done;
    settle_ms=0;
#ifdef __APPLE__
    observe_swap(present_ms);
    // Return unused swap time to the limiter, keeping simulation on
    // absolute boundaries even when the driver returns early.
    if(finish_deadline && mach_absolute_time()<finish_deadline) {
        // Keep the final sleep short to limit timer coalescing.
        if(paced_trace()) {
            uint64_t now=mach_absolute_time();
            if(now+frame_period/16<finish_deadline)
                mach_wait_until(now+(finish_deadline-now)*4/5);
        }
        mach_wait_until(finish_deadline);
        double end=GetTime();
        settle_ms=(end-done)*1000;
        throttle_ms+=settle_ms;
        done=end;
    }
#endif
    frame_boundary(done);
    return W_NIL;
}
static Image screen_pixels(void) {
    rlDrawRenderBatchActive();
#ifdef __APPLE__
    if(context) return read_canvas();
    if(tu_metal_pending()) {
        int w=GetScreenWidth(),h=GetScreenHeight();
        unsigned char *pixels=MemAlloc(w*h*4);
        if(tu_metal_read_film(pixels,w,h))
            return (Image){pixels,w,h,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8};
        MemFree(pixels);
        return (Image){0};
    }
#endif
    return LoadImageFromScreen();
}
V w_tu_read_rgba(V bytes) {
    if(!w_is_bytes(bytes)) return W_FALSE;
    WArray *dst=w_as_array(bytes);
    Image frame=screen_pixels();
    bool ok=frame.data && frame.format==PIXELFORMAT_UNCOMPRESSED_R8G8B8A8 &&
            dst->size==(int64_t)frame.width*frame.height*4;
    if(ok) memcpy((unsigned char *)dst->slots+dst->start,frame.data,dst->size);
    UnloadImage(frame);
    return YES(ok);
}
V w_tu_capture(V file) {
    Image frame=screen_pixels();
    bool ok=frame.data && ExportImage(frame,str(file));
    UnloadImage(frame);
    return YES(ok);
}
#include "map_draw.h"
V w_tu_text(V font,V text,V x,V y,V size,V spacing,V color) {
    int i=slot(font);
#ifdef __APPLE__
    if(active_map && i<FONT_COUNT) return map_text(i,str(text),XY(x,y),F(size),F(spacing),C(color));
#endif
    if(i<FONT_COUNT) DrawTextEx(fonts[i],str(text),XY(x,y),F(size),F(spacing),C(color));
    return W_NIL;
}
V w_tu_text_width(V font,V text,V size,V spacing) {
    int i=slot(font);
    if(i>=FONT_COUNT) return w_int(0);
    return w_int((int)ceilf(MeasureTextEx(fonts[i],str(text),F(size),F(spacing)).x));
}
V w_tu_triangle_2d(V ax,V ay,V bx,V by,V cx,V cy,V color) {
    Vector2 a=XY(ax,ay), b=XY(bx,by), c=XY(cx,cy);
#ifdef __APPLE__
    if(active_map) return map_triangle(a,b,c,C(color));
#endif
    if ((b.x-a.x)*(c.y-a.y) > (b.y-a.y)*(c.x-a.x)) DrawTriangle(a,c,b,C(color));
    else DrawTriangle(a,b,c,C(color));
    return W_NIL;
}
V w_tu_box(V x,V y,V w,V h,V color) {
#ifdef __APPLE__
    if(active_map) return map_rect((Rectangle){I(x),I(y),I(w),I(h)},(Rectangle){0},-1,C(color));
#endif
    DrawRectangle(I(x),I(y),I(w),I(h),C(color));
    return W_NIL;
}
V w_tu_line(V x,V y,V a,V b,V thick,V color) {
#ifdef __APPLE__
    if(active_map) return map_line(XY(x,y),XY(a,b),F(thick),C(color));
#endif
    DrawLineEx(XY(x,y),XY(a,b),F(thick),C(color));
    return W_NIL;
}
V w_tu_disk(V x,V y,V radius,V color) {
#ifdef __APPLE__
    if(active_map) return map_disk(XY(x,y),F(radius),C(color));
#endif
    DrawCircleV(XY(x,y),F(radius),C(color));
    return W_NIL;
}
// Fill an orthographically projected tile in the current 2D draw batch.
V w_tu_tile(V x,V y,V ux,V uy,V vx,V vy,V color) {
    Vector2 p=XY(x,y), u=XY(ux,uy), v=XY(vx,vy);
    Vector2 b=Vector2Add(p,u), d=Vector2Add(p,v), c=Vector2Add(b,v);
    DrawTriangle(p,b,c,C(color));
    DrawTriangle(c,d,p,C(color));
    return W_NIL;
}
V w_tu_halo(V x,V y,V radius,V inner,V outer) {
    DrawCircleGradient(XY(x,y),F(radius),C(inner),C(outer));
    return W_NIL;
}
V w_tu_camera(V x,V y,V z,V tx,V ty,V tz,V size,V perspective) {
    camera=(Camera3D){P(x,y,z),P(tx,ty,tz),{0,1,0},F(size),perspective==W_TRUE ? CAMERA_PERSPECTIVE : CAMERA_ORTHOGRAPHIC};
    return W_NIL;
}
V w_tu_rgb_shadows(V handle,V rgb) {
    Assets *a=assets(handle);
    bool next=rgb==W_TRUE, changed=next!=a->rgb_shadows;
    a->rgb_shadows=next;
    return YES(changed);
}

// Each component needs a full normalized depth. Allocate the wider map
// only for scenes with filters. Keep the depth attachment for opaque Z.
static RenderTexture2D shadow_target(int n,bool rgb) {
    RenderTexture2D t=LoadRenderTexture(n,n);
    if(!rgb || !t.id) return t;
    GLint old=0;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&old);
    glBindTexture(GL_TEXTURE_2D,t.texture.id);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA16,n,n,0,GL_RGBA,GL_UNSIGNED_SHORT,NULL);
    GLint bits=0;
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_RED_SIZE,&bits);
    glBindTexture(GL_TEXTURE_2D,old);
    if(bits!=16) { UnloadRenderTexture(t); return (RenderTexture2D){0}; }
    return t;
}

V w_tu_shadow_size(V handle,V resolution) {
    bool rgb=assets(handle)->rgb_shadows;
    int n=I(resolution);
    if(n!=512 && n!=1024 && n!=2048 && n!=4096) return W_FALSE;
    if(shadow.texture.width==n && shadow_rgb==rgb) return W_TRUE;
    RenderTexture2D target=shadow_target(n,rgb);
    if(!IsRenderTextureValid(target)) return W_FALSE;
    UnloadRenderTexture(shadow);
    shadow=target;
    shadow_rgb=rgb;
    sun_serial++;
    return W_TRUE;
}
V w_tu_calls(V handle) { return w_int(assets(handle)->calls); }
V w_tu_placements(V handle,V level) {
    int i=I(level);
    return w_int(i<0 || i>=8 ? 0 : assets(handle)->placements[i]);
}
static void start_pass(Assets *a,V instancing) {
    a->solid_depth=NULL;
    a->local_sphere=false;
    a->solid_calls=a->shared_corners=0;
    a->trace_bit=0;
    a->segment_culling=false;
    a->view_cells=false;
    a->reused=0;
    a->calls=0;
    a->command_count=0;
    a->recording=false;
    memset(a->placements,0,sizeof(a->placements));
    a->queued=0;
    a->air_layers=false;
    a->glass.enabled=false;
    a->pose_count=0;
    a->instancing=instancing==W_TRUE;
}

// Global samplers must have valid bindings even in shader branches
// which do not read them, including voxelization.
static void lighting_maps(Assets *a) {
    // Unit 7 is outside the six material channels, sun and planar maps.
    Reflection *r=&a->reflection;
    rlActiveTextureSlot(7);
    rlEnableTextureCubemap(r->enabled && r->ready && !r->capturing ? r->target.texture.id : empty_cube);
    unsigned int white=rlGetTextureIdDefault();
    // Even with a zero layer scale the material program has an active
    // 2D sampler. The deferred pass replaces white with the camera grid.
    rlActiveTextureSlot(9);
    rlEnableTexture(white);
    rlActiveTextureSlot(8);
    rlEnableTexture(a->volume.extended && !a->recording && a->volume.surfaces.id ?
                    a->volume.surfaces.texture.id : white);
    unsigned int ids[5]={a->volume.probes.texture.id,a->light_grid.id,
                         a->local_map.texture.id,a->volume.green.id,a->volume.blue.id};
    for(int i=0;i<5;i++) {
        rlActiveTextureSlot(11+i);
        rlEnableTexture(ids[i] ? ids[i] : white);
    }
    rlActiveTextureSlot(0);
}
static void unbind_lighting(void) {
    rlActiveTextureSlot(7);
    rlDisableTextureCubemap();
    rlActiveTextureSlot(8);
    rlDisableTexture();
    rlActiveTextureSlot(10);
    rlDisableTexture();
    rlActiveTextureSlot(9);
    rlDisableTexture();
    for(int i=11;i<=15;i++) { rlActiveTextureSlot(i); rlDisableTexture(); }
    rlActiveTextureSlot(0);
}

// Opt-in diagnostics. Keep the native write buffer independent of any
// managed memory or frame allocations, including during nested captures.
V w_tu_trace_cells(V handle,V count) {
    Assets *a=assets(handle);
    int n=I(count);
    if(n<0 || n>1048576) return W_FALSE;
    if(n!=a->trace_size) {
        unsigned char *trace=n ? MemAlloc(n) : NULL;
        if(n && !trace) return W_FALSE;
        MemFree(a->trace);
        a->trace=trace;
        a->trace_size=n;
    }
    if(n) memset(a->trace,0,n);
    return W_TRUE;
}

V w_tu_cell_trace(V handle) {
    Assets *a=assets(handle);
    if(!a->trace_size) return W_NIL;
    V bytes=w_bytes_new(a->trace_size);
    memcpy(w_as_array(bytes)->slots,a->trace,a->trace_size);
    return bytes;
}

// Project both ends of a caster edit. Scissor the depth and color
// clear together. Only the CPU culling planes change. Keep the original
// projection, viewport and pixel coordinates for every draw.
static int sun_region(V boxes) {
    int n=shadow.texture.width;
    if(!w_is_array(boxes) || !w_as_array(boxes)->size) return n*n;
    float left=n,right=0,bottom=n,top=0;
    for(int j=0;j<w_as_array(boxes)->size;j++) {
        V box=w_array_get(boxes,w_int(j));
        if(!w_is_array(box) || w_as_array(box)->size!=6) return n*n;
        float b[6];
        for(int i=0;i<6;i++) b[i]=F(w_array_get(box,w_int(i)));
        for(int k=0;k<8;k++) {
            Vector3 p={b[(k&1)*3],b[(k&2)?4:1],b[(k&4)?5:2]};
            Vector3 q=Vector3Transform(p,lightVP);
            float x=(q.x+1)*(.5f*n),y=(q.y+1)*(.5f*n);
            if(!isfinite(x) || !isfinite(y)) return n*n;
            left=fminf(left,x); right=fmaxf(right,x);
            bottom=fminf(bottom,y); top=fmaxf(top,y);
        }
    }
    int x=(int)fmaxf(0,floorf(left)-2), y=(int)fmaxf(0,floorf(bottom)-2);
    int w=(int)fminf(n,ceilf(right)+2)-x,h=(int)fminf(n,ceilf(top)+2)-y;
    if(w*h>=n*n*3/4) return n*n;
    rlEnableScissorTest();
    rlScissor(x,y,w,h);
    sun_scissor=true;
    Matrix clip=MatrixIdentity();
    clip.m0=(float)n/w; clip.m5=(float)n/h;
    clip.m12=(float)(n-2*x-w)/w; clip.m13=(float)(n-2*y-h)/h;
    passVP=MatrixMultiply(lightVP,clip);
    return w*h;
}

V w_tu_pass(V handle,V depth,V instancing,V cells,V bit,V dirty) {
    Assets *a=assets(handle);
    start_pass(a,instancing);
    a->view_cells=cells==W_TRUE;
    if(a->trace) {
        a->trace_bit=I(bit);
        if(depth==W_TRUE) memset(a->trace,0,a->trace_size);
    }
    if(depth==W_TRUE) {
        sun_serial++;
        BeginTextureMode(shadow);
        if(a->rgb_shadows) glBlendEquation(GL_MIN);
    } else lighting_maps(a);
    double nearZ=rlGetCullDistanceNear(), farZ=rlGetCullDistanceFar();
    if(camera.projection==CAMERA_PERSPECTIVE) rlSetClipPlanes(0.08,farZ);
    BeginMode3D(camera);
    if(camera.projection==CAMERA_PERSPECTIVE) rlSetClipPlanes(nearZ,farZ);
    Matrix view=rlGetMatrixModelview(), projection=rlGetMatrixProjection();
    // Rounded render dimensions must not move a projected point off
    // its display-space picking ray at odd window widths and heights.
    if(a->target_aspect>0 && depth!=W_TRUE) {
        projection.m0=projection.m5/a->target_aspect;
        rlSetMatrixProjection(projection);
    }
    a->target_aspect=0;
    a->stableVP=MatrixMultiply(view,projection);
    a->eyeDepth=(Vector4){-view.m2,-view.m6,-view.m10,-view.m14};
    a->rasterJitter=a->jitter;
    if(a->jitter.x || a->jitter.y) {
        projection=MatrixMultiply(projection,MatrixTranslate(a->jitter.x,a->jitter.y,0));
        rlSetMatrixProjection(projection);
        a->jitter=(Vector2){0};
    }
    passVP=MatrixMultiply(view,projection);
    if(depth==W_TRUE) {
        lightVP=passVP;
        int pixels=sun_region(dirty);
        ClearBackground(WHITE);
        return w_int(pixels);
    }
    return W_NIL;
}
static void end_cells(Assets *a);
// The first opaque surface normally loses ties to subsequent surfaces
// under raylib's LEQUAL. Preserve that ordering when submitting it last.
// Sample queries are synchronous diagnostics only.
V w_tu_begin_backdrop(V late,V measure) {
    GLuint query=0;
    if(late==W_TRUE) glDepthFunc(GL_LESS);
    if(measure==W_TRUE) {
        glGenQueries(1,&query);
        if(query) glBeginQuery(GL_SAMPLES_PASSED,query);
    }
    return w_int(query);
}

V w_tu_end_backdrop(V late,V ticket) {
    if(late==W_TRUE) glDepthFunc(GL_LEQUAL);
    GLuint query=(GLuint)w_as_int(ticket);
    if(!query) return w_int(-1);
    glEndQuery(GL_SAMPLES_PASSED);
    GLuint samples=0;
    glGetQueryObjectuiv(query,GL_QUERY_RESULT,&samples);
    glDeleteQueries(1,&query);
    return w_int(samples);
}

V w_tu_reused(V handle) { return w_int(assets(handle)->reused); }
V w_tu_finish(V handle,V depth) {
    Assets *a=assets(handle);
    end_cells(a);
    a->trace_bit=0;
    a->view_cells=false;
    a->solid_camera=false;
    EndMode3D();
    if(sun_scissor) {
        rlDisableScissorTest();
        sun_scissor=false;
        passVP=lightVP;
    }
    if(depth!=W_TRUE) unbind_lighting();
    if(depth==W_TRUE) {
        if(a->rgb_shadows) glBlendEquation(GL_FUNC_ADD);
        EndTextureMode();
#ifdef __APPLE__
        if(context) BeginTextureMode(canvas);
#endif
    }
    return W_NIL;
}

static bool valid_program(Shader s) {
    return IsShaderValid(s) && s.id!=rlGetShaderIdDefault();
}

static DrawUniforms draw_uniforms(Shader s) {
    s.locs[SHADER_LOC_MAP_HEIGHT]=GetShaderLocation(s,"shadowMap");
    // Unit 10 is a per-draw binding. Other materials (water in
    // particular) replace it with a planar mirror and unbind it.
    int tree=GetShaderLocation(s,"rayTree");
    s.locs[SHADER_LOC_MAP_BRDF]=tree>=0 ? tree : GetShaderLocation(s,"mirrorMap");
    // Keep the cube sampler distinct from 2D samplers even when the
    // shader executes only its voxelization branch.
    int cubeUnit=7;
    SetShaderValue(s,GetShaderLocation(s,"reflectionMap"),&cubeUnit,SHADER_UNIFORM_INT);
    int layerUnit=9;
    SetShaderValue(s,GetShaderLocation(s,"layerVolume"),&layerUnit,SHADER_UNIFORM_INT);
    s.locs[SHADER_LOC_VERTEX_INSTANCETRANSFORM]=GetShaderLocationAttrib(s,"instanceTransform");
    const char *samplers[CHANNELS]={"texture0","texture1","texture2","texture3","texture4","texture5"};
    for (int j=0;j<CHANNELS;j++) s.locs[SHADER_LOC_MAP_ALBEDO+j]=GetShaderLocation(s,samplers[j]);
    return (DrawUniforms){
        .ray_tree=tree,.sun_disk=GetShaderLocation(s,"sunDisk"),
        .layer_scale=GetShaderLocation(s,"layerScale"),
        .absorption=GetShaderLocation(s,"logFilter"),.slab=GetShaderLocation(s,"slab"),
        .shift=GetShaderLocation(s,"shiftLimit"),.peel=GetShaderLocation(s,"peelMode"),.peel_tex=GetShaderLocation(s,"previousDepth"),.optical_vp=GetShaderLocation(s,"opticalVP"),
        .side=GetShaderLocation(s,"captureSide"), .time=GetShaderLocation(s,"time"),
        .skin=GetShaderLocation(s,"useSkin"), .joints=GetShaderLocation(s,"jointRows[0]"),
        .instances=GetShaderLocation(s,"useInstances"), .detail=GetShaderLocation(s,"detail"),
        .flags=GetShaderLocation(s,"mapFlags"), .coverage=GetShaderLocation(s,"coverage"),
        .double_sided=GetShaderLocation(s,"turealDoubleSided"),
        .color=GetShaderLocation(s,"baseFactor"), .opacity=GetShaderLocation(s,"opacityScale"),
        .mr=GetShaderLocation(s,"mrFactors"), .emission=GetShaderLocation(s,"emissionFactor"),
        .origin=GetShaderLocation(s,"shadowOrigin"), .radius=GetShaderLocation(s,"emitterRadius"),
        .deformation=GetShaderLocation(s,"deformation")
    };
}

static V install_shader(Assets *a,int i,Shader s) {
    if(!valid_program(s)) return W_FALSE;
    // Only a successful replacement invalidates the paired variant.
    if(i==0) release_depth_programs(a);
    if(i==1) release_surface_programs(a);
    a->uniforms[i]=draw_uniforms(s);
    if(a->shaders[i].id) UnloadShader(a->shaders[i]);
    release_deformation(&a->deformation[i]);
    a->shaders[i]=s;
    return W_TRUE;
}

#include "film.h"
#include "reflection.h"
#include "local_shadows.h"
static void select_view(Assets *a);
static void end_surface_draw(Assets *a);
static char *shader_source(V text);
#include "irradiance.h"

static char *shader_source(V text) {
    char small[6];
    const char *bytes;
    size_t size;
    w_str_data(text,small,&bytes,&size);
    if(!size || size>=INT32_MAX || memchr(bytes,0,size)) return NULL;
    char *copy=MemAlloc(size+1);
    if(!copy) return NULL;
    memcpy(copy,bytes,size);
    copy[size]=0;
    return copy;
}

V w_tu_fragment(V handle,V id,V vs,V text) {
    Assets *a=assets(handle);
    int i=slot(id);
    char *vertex=vs==W_NIL ? NULL : shader_source(vs);
    if(!vertex && vs!=W_NIL) return W_FALSE;
    char *fragment=shader_source(text);
    if(!fragment) { MemFree(vertex); return W_FALSE; }
    Shader s=link_material(vertex,fragment);
    MemFree(fragment);
    MemFree(vertex);
    return install_shader(a,i,s);
}

static Shader variant_shader(V vertex,V fragment) {
    char *vs=shader_source(vertex), *fs=shader_source(fragment);
    Shader program={0};
    if(vs && fs) program=link_material(vs,fs);
    MemFree(vs);
    MemFree(fs);
    return program;
}

V w_tu_panorama_program(V handle,V fragment) {
    Assets *a=assets(handle);
    if(a->lamp_panorama.id) return W_TRUE;
    char *fs=shader_source(fragment);
    if(!fs) return W_FALSE;
    Shader shader=LoadShaderFromMemory(NULL,fs);
    MemFree(fs);
    if(!valid_program(shader)) return W_FALSE;
    a->lamp_panorama=shader;
    return W_TRUE;
}

static V depth_program(SolidDepth *variant,V vertex,V fragment) {
    Shader program=variant_shader(vertex,fragment);
    if(!valid_program(program)) return W_FALSE;
    if(variant->shader.id) UnloadShader(variant->shader);
    *variant=(SolidDepth){program,GetShaderLocation(program,"time"),GetShaderLocation(program,"mapFlags"),
        GetShaderLocation(program,"shadowOrigin"),GetShaderLocation(program,"emitterRadius")};
    return W_TRUE;
}

V w_tu_sun_program(V handle,V vertex,V fragment) {
    return depth_program(&assets(handle)->sun_program,vertex,fragment);
}

V w_tu_local_program(V handle,V vertex,V fragment) {
    return depth_program(&assets(handle)->local_program,vertex,fragment);
}

V w_tu_sun_pass(V handle,V enabled,V seconds,V radius,V boundary) {
    Assets *a=assets(handle);
    if(enabled==W_TRUE && a->sun_program.shader.id) a->solid_depth=&a->sun_program;
    a->shadow_seconds=F(seconds);
    a->sun_disk=XY(radius,boundary);
    a->solid_calls=0;
    a->shared_corners=0;
    return W_NIL;
}

V w_tu_shared_corners(V handle) { return w_int(assets(handle)->shared_corners); }
V w_tu_solid_calls(V handle) { return w_int(assets(handle)->solid_calls); }

// Optional variant of the stock material. Keep the same material slot
// available to custom shaders. A link failure leaves the base path usable.
V w_tu_surface_program(V handle,V vertex,V fragment,V plain) {
    Assets *a=assets(handle);
    Shader program=variant_shader(vertex,fragment);
    if(!valid_program(program)) return W_FALSE;
    int i=plain==W_TRUE;
    if(a->surface_program[i].id) UnloadShader(a->surface_program[i]);
    a->surface_uniforms[i]=draw_uniforms(program);
    a->surface_program[i]=program;
    return W_TRUE;
}

V w_tu_camera_program(V handle,V vertex,V fragment) {
    Assets *a=assets(handle);
    Shader program=variant_shader(vertex,fragment);
    if(!valid_program(program)) return W_FALSE;
    if(a->camera_program.id) UnloadShader(a->camera_program);
    a->camera_uniforms=draw_uniforms(program);
    a->camera_program=program;
    return W_TRUE;
}

V w_tu_camera_coverage(V handle,V enabled) {
    Assets *a=assets(handle);
    a->solid_draws=a->solid_triangles=0;
    a->solid_camera=enabled==W_TRUE && a->camera_program.id && camera.position.y>=camera.target.y;
    if(a->solid_camera) a->coverage_view=rlGetMatrixModelview();
    return W_NIL;
}
V w_tu_solid_draws(V handle) { return w_int(assets(handle)->solid_draws); }
V w_tu_solid_triangles(V handle) { return w_int(assets(handle)->solid_triangles); }

V w_tu_drop_shader(V handle,V id) {
    Assets *a=assets(handle);
    release_deformation(&a->deformation[slot(id)]);
    if(slot(id)==0) release_depth_programs(a);
    if(slot(id)==1) release_surface_programs(a);
    Shader *s=&a->shaders[slot(id)];
    if(s->id) UnloadShader(*s);
    *s=(Shader){0};
    return W_NIL;
}
#include "deform.h"
#include "textures.h"
#include "pattern.h"
// The codec supplies either RGBA8 or one scalar byte per pixel. raylib
// uploads synchronously. The input buffer remains owned by Tungsten.
V w_tu_stage(V handle,V channel,V width,V height,V bytes,V mips) {
    Assets *a=assets(handle);
    int j=I(channel), w=I(width), h=I(height);
    if(j<0 || j>=CHANNELS || w<=0 || h<=0 || !w_is_bytes(bytes)) return W_FALSE;
    WArray *buffer=w_as_array(bytes);
    int64_t count=(int64_t)w*h;
    int format=PIXELFORMAT_UNCOMPRESSED_R8G8B8A8;
    if(buffer->size==count) format=PIXELFORMAT_UNCOMPRESSED_GRAYSCALE;
    else if(count>INT32_MAX/4 || buffer->size!=4*count) return W_FALSE;
    Image image={(unsigned char *)buffer->slots+buffer->start,w,h,1,format};
    Texture2D t=LoadTextureFromImage(image);
    if(!IsTextureValid(t)) return W_FALSE;
    if(mips==W_TRUE) GenTextureMipmaps(&t);
    SetTextureFilter(t,mips!=W_TRUE ? TEXTURE_FILTER_POINT :
        (t.mipmaps>1 ? TEXTURE_FILTER_TRILINEAR : TEXTURE_FILTER_BILINEAR));
    SetTextureWrap(t,TEXTURE_WRAP_REPEAT);
    if(a->pending[j].id) UnloadTexture(a->pending[j]);
    a->pending[j]=t;
    return W_TRUE;
}
// Replace a tightly packed region of an uncompressed, single-level map.
// Validate the entire request before changing any pixels. An odd-width
// R8 region has no implicit padding between rows.
V w_tu_update_pixels(V handle,V id,V channel,V x,V y,V width,V height,V bytes) {
    Assets *a=assets(handle);
    int j=I(channel), left=I(x), top=I(y), w=I(width), h=I(height);
    if(j<0 || j>=CHANNELS || left<0 || top<0 || w<=0 || h<=0 || !w_is_bytes(bytes)) return W_FALSE;
    Texture2D t=a->textures[slot(id)][j];
    if(!t.id || t.mipmaps!=1 || w>t.width-left || h>t.height-top) return W_FALSE;
    int stride=t.format==PIXELFORMAT_UNCOMPRESSED_GRAYSCALE ? 1 :
               t.format==PIXELFORMAT_UNCOMPRESSED_R8G8B8A8 ? 4 : 0;
    WArray *data=w_as_array(bytes);
    if(!stride || data->size!=(int64_t)w*h*stride) return W_FALSE;
    int prior=1;
    if(stride==1) {
        glGetIntegerv(GL_UNPACK_ALIGNMENT,&prior);
        if(prior!=1) glPixelStorei(GL_UNPACK_ALIGNMENT,1);
    }
    UpdateTextureRec(t,(Rectangle){left,top,w,h},(unsigned char *)data->slots+data->start);
    if(!j) a->alpha_revision[slot(id)]++;
    if(prior!=1) glPixelStorei(GL_UNPACK_ALIGNMENT,prior);
    return W_TRUE;
}
V w_tu_discard(V handle) {
    clear_maps(assets(handle)->pending);
    return W_NIL;
}
V w_tu_publish(V handle,V id,V replace) {
    Assets *a=assets(handle);
    Texture2D *target=a->textures[slot(id)];
    for(int j=0;j<CHANNELS;j++) {
        if(!a->pending[j].id && replace!=W_TRUE) continue;
        if(target[j].id) UnloadTexture(target[j]);
        target[j]=a->pending[j];
        if(!j) a->alpha_revision[slot(id)]++;
        a->pending[j]=(Texture2D){0};
    }
    return W_TRUE;
}
V w_tu_drop_model(V handle,V id) {
    Assets *a=assets(handle);
    clear_geometry(&a->models[slot(id)]);
    a->model_revision[slot(id)]++;
    return W_NIL;
}
V w_tu_drop_surface(V handle,V id) {
    Assets *a=assets(handle);
    int i=slot(id);
    clear_maps(a->textures[i]);
    a->alpha_revision[i]++;
    return w_tu_drop_shader(handle,id);
}
static Vector3 midpoint(BoundingBox b) {
    return Vector3Scale(Vector3Add(b.min,b.max),0.5f);
}

static const Layer gltf_default={
    .mode=OPAQUE,.cutoff=.5f,.normal_scale=1,.occlusion=1,
    .color={1,1,1,1},.mr={1,1}
};

V w_tu_stage_model(V handle,V path,V materials,V joints) {
    Assets *a=assets(handle);
    Geometry *g=&a->staged;
    clear_geometry(g);
    const char *file=str(path);
    if(!FileExists(file)) return W_FALSE;
    Model m=LoadModel(file);
    // raylib reserves material 0 for primitives without a material index.
    // Check that ordering before committing a slot replacement.
    int expected=I(materials);
    if(!IsModelValid(m) || (expected && expected!=m.materialCount)) {
        release_model(m);
        return W_FALSE;
    }
    g->model=m;
    if(expected) {
        g->layers=MemAlloc(expected*sizeof(Layer));
        if(!g->layers) return W_FALSE;
        g->layers[0]=gltf_default;
    }
    g->centers=MemAlloc(m.meshCount*sizeof(Vector3));
    if(!g->centers) return W_FALSE;
    if(I(joints)>0) {
        g->skins=MemAlloc(m.meshCount*sizeof(Skin *));
        if(!g->skins) return W_FALSE;
        memset(g->skins,0,m.meshCount*sizeof(Skin *));
    }
    int skinned=0;
    for(int j=0;j<m.meshCount;j++) {
        if(m.meshMaterial[j]<0 || m.meshMaterial[j]>=m.materialCount) return W_FALSE;
        if(g->skins && m.meshes[j].boneIndices) {
            g->skins[j]=bind_skin(m.meshes[j],NULL,I(joints));
            if(!g->skins[j]) return W_FALSE;
            skinned++;
        }
        BoundingBox b=GetMeshBoundingBox(m.meshes[j]);
        g->centers[j]=midpoint(b);
        if(j==0) g->bounds=b;
        g->bounds.min=Vector3Min(g->bounds.min,b.min);
        g->bounds.max=Vector3Max(g->bounds.max,b.max);
    }
    return YES(!g->skins || skinned);
}
V w_tu_factors(V handle,V index,V metal,V rough,V red,V green,V blue,V r,V g,V b,V alpha,
               V mode,V cutoff,V sided,V scale,V occlusion) {
    Geometry *geo=&assets(handle)->staged;
    int j=I(index);
    if(!geo->layers || j<=0 || j>=geo->model.materialCount) { w_raise(w_string("Invalid material")); return W_NIL; }
    geo->layers[j]=(Layer){
        .mode=I(mode),.cutoff=F(cutoff),.two_sided=sided==W_TRUE,
        .normal_scale=F(scale),.occlusion=F(occlusion),
        .color={F(r),F(g),F(b),F(alpha)},.mr={F(metal),F(rough)},.emission=P(red,green,blue)
    };
    int loaded=0;
    for(int k=0;k<CHANNELS;k++) {
        Texture2D t=geo->model.materials[j].maps[k].texture;
        if(t.id && t.id!=rlGetTextureIdDefault()) loaded|=1<<k;
    }
    return w_int(loaded);
}
// An extension may supersede a PNG that raylib already loaded. Other
// materials can still use that fallback, or share the new map.
static void assign_map(Model *model,int j,int k,Texture2D value) {
    MaterialMap *map=&model->materials[j].maps[k];
    Texture2D old=map->texture;
    map->texture=value;
    if(!old.id || old.id==rlGetTextureIdDefault()) return;
    for(int p=0;p<model->materialCount;p++)
        for(int q=0;q<=MATERIAL_MAP_HEIGHT;q++)
            if(model->materials[p].maps[q].texture.id==old.id) return;
    UnloadTexture(old);
}

V w_tu_share_map(V handle,V index,V source,V channel) {
    Model *model=&assets(handle)->staged.model;
    int j=I(index),prev=I(source),k=I(channel);
    if(prev<1 || prev>=j || j>=model->materialCount || k<0 || k>=CHANNELS) {
        w_raise(w_string("Invalid shared texture"));
        return W_NIL;
    }
    assign_map(model,j,k,model->materials[prev].maps[k].texture);
    return W_NIL;
}

V w_tu_fill_maps(V handle,V index) {
    Assets *a=assets(handle);
    int j=I(index);
    if(j<=0 || j>=a->staged.model.materialCount) { w_raise(w_string("Invalid material")); return W_NIL; }
    for(int k=0;k<CHANNELS;k++) if(a->pending[k].id) {
        assign_map(&a->staged.model,j,k,a->pending[k]);
        a->pending[k]=(Texture2D){0};
    }
    return W_NIL;
}
// A geometry-only stage has empty texture slots. Copy handles only after
// validating the entire layout so discard is atomic even on allocation
// failure. The final owner frees each distinct texture in release_model.
V w_tu_inherit_maps(V handle,V id) {
    Assets *a=assets(handle);
    Geometry *src=&a->models[slot(id)],*dst=&a->staged;
    int count=src->model.materialCount;
    if(!src->layers || !dst->layers || count!=dst->model.materialCount || dst->map_owners)
        return W_FALSE;
    for(int j=0;j<count;j++) for(int k=0;k<=MATERIAL_MAP_HEIGHT;k++) {
        unsigned int current=dst->model.materials[j].maps[k].texture.id;
        if(current && current!=rlGetTextureIdDefault()) return W_FALSE;
    }
    if(!src->map_owners) {
        src->map_owners=MemAlloc(sizeof *src->map_owners);
        if(!src->map_owners) return W_FALSE;
        *src->map_owners=1;
    }
    dst->map_owners=src->map_owners;
    ++*dst->map_owners;
    for(int j=0;j<count;j++) for(int k=0;k<=MATERIAL_MAP_HEIGHT;k++)
        dst->model.materials[j].maps[k].texture=src->model.materials[j].maps[k].texture;
    return W_TRUE;
}

V w_tu_commit_model(V handle,V id) {
    Assets *a=assets(handle);
    int i=slot(id);
    clear_geometry(&a->models[i]);
    a->models[i]=a->staged;
    a->model_revision[i]++;
    a->staged=(Geometry){0};
    return W_NIL;
}
V w_tu_discard_model(V handle) {
    Assets *a=assets(handle);
    clear_geometry(&a->staged);
    clear_maps(a->pending);
    return W_NIL;
}
V w_tu_model_triangles(V handle,V id) {
    const Model *m=&assets(handle)->models[slot(id)].model;
    int64_t count=0;
    for(int i=0;i<m->meshCount;i++) count+=m->meshes[i].triangleCount;
    return w_int(count);
}
V w_tu_bound(V handle,V id,V index) {
    Assets *a=assets(handle);
    BoundingBox b=a->models[slot(id)].bounds;
    int axis=I(index);
    Vector3 v=axis<3 ? b.min : b.max;
    return w_float(axis%3==0 ? v.x : axis%3==1 ? v.y : v.z);
}
static V set_material_uniform(Shader s,V name,V count,V integer,V x,V y,V z,V w) {
    int n=I(count);
    if(!s.id || n<1 || n>4) return W_FALSE;
    int location=GetShaderLocation(s,str(name));
    if(location<0) return W_FALSE;
    if(integer==W_TRUE) {
        int values[]={I(x),I(y),I(z),I(w)};
        SetShaderValue(s,location,values,SHADER_UNIFORM_INT+n-1);
    } else {
        float values[]={F(x),F(y),F(z),F(w)};
        SetShaderValue(s,location,values,SHADER_UNIFORM_FLOAT+n-1);
    }
    return W_TRUE;
}
V w_tu_uniform(V handle,V id,V name,V count,V integer,V x,V y,V z,V w) {
    Assets *a=assets(handle);
    int i=slot(id);
    V ok=set_material_uniform(a->shaders[i],name,count,integer,x,y,z,w);
    if(ok==W_TRUE && i==1 && a->camera_program.id) {
        if(I(count)==4 && integer!=W_TRUE) {
            if(!strcmp(str(name),"subjectA")) a->subjects[0]=(Vector4){F(x),F(y),F(z),F(w)};
            if(!strcmp(str(name),"subjectB")) a->subjects[1]=(Vector4){F(x),F(y),F(z),F(w)};
        }
        set_material_uniform(a->camera_program,name,count,integer,x,y,z,w);
    }
    return ok;
}
V w_tu_light_grid(V handle,V data,V x,V z,V step,V side,V scales) {
    Assets *a=assets(handle);
    Texture2D next={0};
    int n=I(side);
    if(n<0 || n>64 || !w_is_array(scales)) return W_FALSE;
    WArray *widths=w_as_array(scales);
    if(widths->ebits!=-32 || widths->size>256 || (widths->size==0)!=(n==0)) return W_FALSE;
    if(n>0) {
        if(!w_is_array(data)) return W_FALSE;
        WArray *src=w_as_array(data);
        if(src->ebits!=-32 || src->size<4*n*n || src->size%1024 || src->size>2048*1024) return W_FALSE;
        Image image={(float *)src->slots+src->start,256,(int)(src->size/1024),1,PIXELFORMAT_UNCOMPRESSED_R32G32B32A32};
        next=LoadTextureFromImage(image);
        if(!IsTextureValid(next)) return W_FALSE;
        SetTextureFilter(next,TEXTURE_FILTER_POINT);
    }
    if(a->light_grid.id) UnloadTexture(a->light_grid);
    a->light_grid=next;
    a->fixed_count=(int)widths->size;
    if(a->fixed_count) memcpy(a->lamp_widths,(float *)widths->slots+widths->start,a->fixed_count*sizeof(float));
    a->light_bounds=(Vector4){F(x),F(z),F(step),(float)n};
    return W_TRUE;
}

V w_tu_fixed_width(V handle,V index,V value) {
    Assets *a=assets(handle);
    int i=I(index);
    float width=F(value);
    if(i<0 || i>=a->fixed_count || !(width>=0 && width<=16)) return W_FALSE;
    a->lamp_widths[i]=width;
    return W_TRUE;
}

V w_tu_light(V handle,V index,V x,V y,V z,V radius,V dx,V dy,V dz,V outer,V r,V g,V b,V inner,V spread) {
    Assets *a=assets(handle);
    int i=I(index);
    if(i<0 || i>=LIGHTS) { w_raise(w_string("Invalid light")); return W_NIL; }
    a->sources[i]=(Vector4){F(x),F(y),F(z),F(radius)};
    a->directions[i]=(Vector4){F(dx),F(dy),F(dz),F(outer)};
    a->intensities[i]=(Vector4){F(r),F(g),F(b),F(inner)};
    a->lamp_widths[a->fixed_count+i]=F(spread);
    return W_NIL;
}

static void bind_lamps(Assets *a,Shader s,int n) {
    SetShaderValue(s,GetShaderLocation(s,"lightCount"),&n,SHADER_UNIFORM_INT);
    int atlas=GetShaderLocation(s,"lightAtlas");
    if(atlas>=0) {
        int unit=12;
        SetShaderValue(s,atlas,&unit,SHADER_UNIFORM_INT);
        SetShaderValue(s,GetShaderLocation(s,"lightBounds"),&a->light_bounds,SHADER_UNIFORM_VEC4);
    }
    int local=GetShaderLocation(s,"localMap");
    if(local>=0) {
        int unit=13;
        SetShaderValue(s,local,&unit,SHADER_UNIFORM_INT);
        SetShaderValue(s,GetShaderLocation(s,"localLayout"),a->local_layout,SHADER_UNIFORM_IVEC3);
        Vector2 disk=a->local_disk;
        // A comparison wipe is specified in camera raster pixels. Keep
        // the same screen fraction at every planar mirror resolution.
        if(disk.y>0 && a->targets[0].id && a->targets[1].texture.width &&
           rlGetActiveFramebuffer()==a->targets[0].id)
            disk.y*=(float)a->targets[0].texture.width/a->targets[1].texture.width;
        SetShaderValue(s,GetShaderLocation(s,"localDisk"),&disk,SHADER_UNIFORM_VEC2);
        if(disk.x>0 && a->local_layout[0] && n>=0 && n<=LIGHTS && a->fixed_count+n>0) {
            int widths=GetShaderLocation(s,"lampWidths[0]");
            if(widths>=0) SetShaderValueV(s,widths,a->lamp_widths,SHADER_UNIFORM_VEC4,(a->fixed_count+n+3)/4);
        }
    }
    if(n>0 && n<=LIGHTS) {
        SetShaderValueV(s,GetShaderLocation(s,"lightSource[0]"),a->sources,SHADER_UNIFORM_VEC4,n);
        SetShaderValueV(s,GetShaderLocation(s,"lightDirection[0]"),a->directions,SHADER_UNIFORM_VEC4,n);
        SetShaderValueV(s,GetShaderLocation(s,"lightPower[0]"),a->intensities,SHADER_UNIFORM_VEC4,n);
    }
}

#include "atmosphere.h"

static void bind_material(Assets *a,Shader s,int disk,V seconds,V sx,V sy,V sz,V level,V channel,V night,V count) {
    int n=I(count);
    bind_volume(&a->volume,s);
    bind_reflection(&a->reflection,s,channel);
    bind_rays(a->rays,s);
    float dark=Clamp(F(night),0,1);
    SetShaderValue(s,GetShaderLocation(s,"night"),&dark,SHADER_UNIFORM_FLOAT);
    bind_lamps(a,s,n);
    if(disk>=0) SetShaderValue(s,disk,&a->sun_disk,SHADER_UNIFORM_VEC2);
    Vector3 sun=P(sx,sy,sz);
    float t=F(seconds), sea=F(level);
    int view=I(channel);
    SetShaderValue(s,GetShaderLocation(s,"channelView"),&view,SHADER_UNIFORM_INT);
    SetShaderValue(s,GetShaderLocation(s,"seaLevel"),&sea,SHADER_UNIFORM_FLOAT);
    SetShaderValue(s,GetShaderLocation(s,"time"),&t,SHADER_UNIFORM_FLOAT);
    SetShaderValue(s,GetShaderLocation(s,"sun"),&sun,SHADER_UNIFORM_VEC3);
    SetShaderValue(s,GetShaderLocation(s,"viewPos"),&camera.position,SHADER_UNIFORM_VEC3);
    Vector3 towards=Vector3Normalize(Vector3Subtract(camera.position,camera.target));
    SetShaderValue(s,GetShaderLocation(s,"towardsEye"),&towards,SHADER_UNIFORM_VEC3);
    SetShaderValueMatrix(s,GetShaderLocation(s,"lightVP"),lightVP);
}

V w_tu_bind(V handle,V id,V seconds,V sx,V sy,V sz,V level,V channel,V night,V count) {
    Assets *a=assets(handle);
    int i=slot(id);
    if(i==1 && a->solid_camera)
        bind_material(a,a->camera_program,a->camera_uniforms.sun_disk,seconds,sx,sy,sz,level,channel,night,count);
    bind_material(a,a->shaders[i],a->uniforms[i].sun_disk,seconds,sx,sy,sz,level,channel,night,count);
    return W_NIL;
}

// Reuse a scene's CPU scratch space for every static batch. After upload,
// only the GPU buffers and the local bounds belong to the retained mesh.
static void *grow_buffer(void *ptr, int count, int stride) {
    void *result=MemRealloc(ptr,count*stride);
    if(!result) w_raise(w_string("Cannot grow triangle buffer"));
    return result;
}

V w_tu_weights(V handle,V i,V wi,V j,V wj,V k,V wk,V l,V wl) {
    Assets *a=assets(handle);
    Influence next={{I(i),I(j),I(k),I(l)},{F(wi),F(wj),F(wk),F(wl)}};
    if(!normalize_weights(&next,JOINTS)) { w_raise(w_string("Invalid joint weights")); return W_NIL; }
    if(!a->weighted && a->draft.vertexCount) { w_raise(w_string("Set weights before drawing")); return W_NIL; }
    a->weighted=true;
    a->weight=next;
    return W_NIL;
}

V w_tu_corner_weights(V handle,V corner,V i,V wi,V j,V wj,V k,V wk,V l,V wl) {
    Assets *a=assets(handle);
    int n=I(corner);
    Influence value={{I(i),I(j),I(k),I(l)},{F(wi),F(wj),F(wk),F(wl)}};
    if(!a->weighted || a->draft.vertexCount<3 || n<0 || n>2 || !normalize_weights(&value,JOINTS)) {
        w_raise(w_string("Expected valid weights and a corner of a weighted triangle"));
        return W_NIL;
    }
    a->weights[a->draft.vertexCount-3+n]=value;
    return W_NIL;
}

V w_tu_triangle(V handle,V ax,V ay,V az,V bx,V by,V bz,V cx,V cy,V cz,V color) {
    Assets *a=assets(handle);
    if(a->draft.vertexCount+3>a->capacity) {
        if(a->capacity>=(1<<24)) { w_raise(w_string("Mesh too large")); return W_NIL; }
        int n=a->capacity ? a->capacity*2 : 4096;
        a->draft.vertices=grow_buffer(a->draft.vertices,n,3*sizeof(float));
        a->draft.normals=grow_buffer(a->draft.normals,n,3*sizeof(float));
        a->draft.texcoords=grow_buffer(a->draft.texcoords,n,2*sizeof(float));
        a->draft.colors=grow_buffer(a->draft.colors,n,sizeof(Color));
        a->capacity=n;
    }
    if(a->weighted) {
        if(a->draft.vertexCount+3>a->weight_capacity) {
            int count=a->weight_capacity ? a->weight_capacity*2 : 256;
            a->weights=grow_buffer(a->weights,count,sizeof(Influence));
            a->weight_capacity=count;
        }
        for(int k=0;k<3;k++) a->weights[a->draft.vertexCount+k]=a->weight;
    }
    Vector3 p[3]={P(ax,ay,az),P(bx,by,bz),P(cx,cy,cz)};
    Vector3 n=Vector3Normalize(Vector3CrossProduct(Vector3Subtract(p[1],p[0]),Vector3Subtract(p[2],p[0])));
    Color c=C(color);
    for(int j=0;j<3;j++) {
        int k=a->draft.vertexCount++;
        memcpy(&a->draft.vertices[k*3],&p[j],sizeof(Vector3));
        memcpy(&a->draft.normals[k*3],&n,sizeof(Vector3));
        memcpy(&a->draft.colors[k*4],&c,sizeof(Color));
        a->draft.texcoords[2*k]=fabsf(n.x)>0.7f ? p[j].z : p[j].x;
        a->draft.texcoords[2*k+1]=fabsf(n.y)>0.7f ? p[j].z : -p[j].y;
    }
    a->draft.triangleCount++;
    return W_NIL;
}
V w_tu_normals(V handle,V ax,V ay,V az,V bx,V by,V bz,V cx,V cy,V cz) {
    Mesh *draft=&assets(handle)->draft;
    if(draft->vertexCount<3) { w_raise(w_string("Expected a triangle")); return W_NIL; }
    Vector3 normals[]={P(ax,ay,az),P(bx,by,bz),P(cx,cy,cz)};
    for(int i=0;i<3;i++) {
        Vector3 n=Vector3Normalize(normals[i]);
        memcpy(&draft->normals[(draft->vertexCount-3+i)*3],&n,sizeof n);
    }
    return W_NIL;
}
static V bounds_array(BoundingBox b) {
    V result=w_array_new_empty();
    float values[]={b.min.x,b.min.y,b.min.z,b.max.x,b.max.y,b.max.z};
    for(int i=0;i<6;i++) w_array_push(result,w_float(values[i]));
    return result;
}

static void append_segment(Assets *a,Segment part) {
    if(a->segment_count==a->segment_capacity) {
        int n=a->segment_capacity ? 2*a->segment_capacity : 16;
        a->draft_segments=grow_buffer(a->draft_segments,n,sizeof(Segment));
        a->segment_capacity=n;
    }
    a->draft_segments[a->segment_count++]=part;
}

// Take the bounds of the triangles since the last marker. Mesh upload
// still discards CPU vertices, including when a whole segment disappears.
V w_tu_segment(V handle,V wind,V cell) {
    Assets *a=assets(handle);
    Mesh m=a->draft;
    int first=a->segment;
    a->segment=m.vertexCount;
    if(first>=m.vertexCount) return W_NIL;
    m.vertices+=3*first;
    m.vertexCount-=first;
    BoundingBox b=GetMeshBoundingBox(m);
    bool moves=false;
    unsigned char alpha=255;
    for(int i=first;i<a->segment;i++) {
        int tag=m.colors[4*i+3];
        if(tag<alpha) alpha=tag;
        if(tag!=251 && tag!=252) continue;
        moves=true;
        if(wind!=W_TRUE) continue;
        // Bound the full displacement in world.vs, including time zero.
        Vector3 p={m.vertices[3*(i-first)],m.vertices[3*(i-first)+1],m.vertices[3*(i-first)+2]};
        Vector3 d=tag==251 ? (Vector3){.018f,0,.009f} : (Vector3){0,.031f,.112f};
        extend(&b,Vector3Subtract(p,d),false);
        extend(&b,Vector3Add(p,d),false);
    }
    append_segment(a,(Segment){b,first,a->segment,I(cell),moves,false,alpha,0});
    return bounds_array(b);
}

static Batch *mesh_slot(Assets *a,int i) {
    if(i<0 || i>=65536) { w_raise(w_string("Invalid mesh slot")); return NULL; }
    if(i>=a->count) {
        int count=a->count ? a->count : 16;
        while(i>=count) count*=2;
        Batch *b=MemRealloc(a->batches,count*sizeof *b);
        if(!b) { w_raise(w_string("Cannot allocate mesh slots")); return NULL; }
        memset(b+a->count,0,(count-a->count)*sizeof *b);
        a->batches=b;
        a->count=count;
    }
    return &a->batches[i];
}

#include "page.h"
#include "page_reader.h"
#include "patch.h"
#include "pack.h"

V w_tu_sun_bytes(V handle,V id) {
    Assets *a=assets(handle);
    int i=I(id);
    if(i<0 || i>=a->count || !a->batches[i].sun_vao) return w_int(0);
    return w_int(a->batches[i].mesh.vertexCount*sizeof(uint16_t));
}

// Swap entire static uploads, including indices, mirrors and cell bounds.
// Scene nodes keep their slot numbers. Neither VAO changes ownership twice.
static bool static_upload(Batch *b) {
    return b->mesh.vertexCount && !b->pages && !b->skin && !b->packed &&
           !b->mesh.vertices && b->segment_count;
}

V w_tu_exchange(V handle,V first,V second) {
    Assets *a=assets(handle);
    int x=I(first), y=I(second);
    if(x<0 || y<0 || x>=a->count || y>=a->count || x==y ||
       a->draft.vertexCount || a->retained_slot || a->segment_count ||
       !static_upload(a->batches+x) || !static_upload(a->batches+y)) return W_FALSE;
    Batch tmp=a->batches[x];
    a->batches[x]=a->batches[y];
    a->batches[y]=tmp;
    return W_TRUE;
}

V w_tu_upload(V handle,V id,V pickable,V mirror_limit,V indexed,V origin) {
    Assets *a=assets(handle);
#ifdef __APPLE__
    if(a->map) {
        Mesh mesh=a->draft;
        if(I(id)<0 || I(id)>=65536 || a->weighted || a->segment_count || I(origin)>=0 ||
           pickable==W_TRUE || indexed==W_TRUE || !tu_map_upload(a->map,I(id),mesh.vertexCount,mesh.vertices,mesh.normals,mesh.colors)) {
            w_raise(w_string("Metal maps require plain, unsegmented triangle batches"));
            return W_NIL;
        }
        a->draft.vertexCount=a->draft.triangleCount=0;
        return w_int(mesh.triangleCount);
    }
#endif
    Batch *batch=mesh_slot(a,I(id));
    if(!batch) return W_NIL;
    int from=I(origin);
    if(from>=0 && (from>=a->count || !static_upload(a->batches+from) ||
       pickable==W_TRUE || a->weighted || batch->mesh.vertexCount || batch->pages ||
       !a->segment_count || a->segment!=a->draft.vertexCount)) {
        w_raise(w_string("Expected an empty destination and a segmented static source"));
        return W_NIL;
    }
    int limit=I(mirror_limit);
    if(limit>0) {
        int64_t available=a->mirrors.limit-a->mirrors.bytes;
        if(batch->mirror) available+=(int64_t)batch->mesh.vertexCount*36;
        if(available<limit) limit=(int)available;
    }
    if(a->retained_slot) batch->trace_version=0;
    if(a->retained_slot) return patch_mesh(a,batch,from>=0 ? from : I(id),pickable==W_TRUE,limit);
    Mesh next=a->draft;
    Skin *skin=NULL;
    if(next.vertexCount) {
        UploadMesh(&next,false);
        if(a->weighted) {
            skin=bind_skin(next,a->weights,JOINTS);
            if(!skin) {
                next.vertices=next.normals=next.texcoords=NULL;
                next.colors=NULL;
                UnloadMesh(next);
                w_raise(w_string("Cannot bind procedural skin"));
                return W_NIL;
            }
        }
    }
    // A complete segment list already measured every position and
    // alpha byte. Don't scan the streams again on a terrain upload.
    // Only publish new metadata after a successful skin bind.
    bool segmented=!skin && a->segment_count && a->segment==next.vertexCount;
    batch->wind=false;
    batch->min_alpha=255;
    if(!segmented && next.vertexCount) {
        batch->bounds=GetMeshBoundingBox(next);
        for(int j=0;j<next.vertexCount;j++) {
            int tag=next.colors[4*j+3];
            if(tag<batch->min_alpha) batch->min_alpha=tag;
            if(tag==251 || tag==252) batch->wind=true;
        }
    }
    next.vertices=NULL;
    if(pickable==W_TRUE && next.vertexCount) {
        size_t length=3*sizeof(float)*next.vertexCount;
        next.vertices=MemAlloc(length);
        if(next.vertices) memcpy(next.vertices,a->draft.vertices,length);
    }
    next.normals=NULL;
    next.texcoords=NULL;
    next.colors=NULL;
    release_batch_mesh(batch);
    MemFree(batch->segments);
    batch->segments=NULL;
    batch->segment_count=0;
    // An unmarked tail, or deformation by a skeleton, requires the
    // ordinary whole-mesh path. Markers never drop geometry.
    if(segmented) {
        if(pickable!=W_TRUE) mirror_mesh(&a->mirrors,batch,a->draft,limit);
        batch->segments=a->draft_segments;
        batch->segment_count=a->segment_count;
        a->draft_segments=NULL;
        a->segment_capacity=0;
        for(int j=0;j<batch->segment_count;j++) {
            Segment part=batch->segments[j];
            extend(&batch->bounds,part.bounds.min,j==0);
            extend(&batch->bounds,part.bounds.max,false);
            batch->wind|=part.wind;
            if(part.min_alpha<batch->min_alpha) batch->min_alpha=part.min_alpha;
        }
    }
    a->segment_count=0;
    free_skin(batch->skin);
    batch->skin=skin;
    batch->mesh=next;
    if(indexed==W_TRUE) index_sun(batch,a->draft.vertices,a->draft.colors);
    a->weighted=false;
    a->segment=0;
    a->draft.vertexCount=0;
    a->draft.triangleCount=0;
    return w_int(batch->mesh.triangleCount);
}

// Project the local AABB onto each clip plane. An object can be skipped
// only if every corner is outside the same plane, even under rotation.
static bool outside_clip(BoundingBox b, Matrix m) {
    Vector3 mid=Vector3Scale(Vector3Add(b.max,b.min),.5f);
    Vector3 r=Vector3Scale(Vector3Subtract(b.max,b.min),.5f);
    Vector3 c=Vector3Transform(mid,m);
    float w=mid.x*m.m3 + mid.y*m.m7 + mid.z*m.m11 + m.m15;
    for(int sign=-1;sign<=1;sign+=2) {
        float x=sign*m.m3, y=sign*m.m7, z=sign*m.m11;
        if(sign*c.x-w > r.x*fabsf(m.m0-x)+r.y*fabsf(m.m4-y)+r.z*fabsf(m.m8-z)) return true;
        if(sign*c.y-w > r.x*fabsf(m.m1-x)+r.y*fabsf(m.m5-y)+r.z*fabsf(m.m9-z)) return true;
        if(sign*c.z-w > r.x*fabsf(m.m2-x)+r.y*fabsf(m.m6-y)+r.z*fabsf(m.m10-z)) return true;
    }
    return false;
}

static bool outside(BoundingBox b, Matrix world) {
    return outside_clip(b,MatrixMultiply(world,passVP));
}

// A face frustum includes the corners of a cube. shadow.fs discards
// every fragment beyond the spherical reach. Project the local box
// onto the world axes before testing the closest point to the lamp.
static bool beyond_lamp(const Assets *a,BoundingBox b,Matrix m) {
    Vector3 c=Vector3Transform(Vector3Scale(Vector3Add(b.min,b.max),.5f),m);
    Vector3 r=Vector3Scale(Vector3Subtract(b.max,b.min),.5f);
    Vector4 p=a->localOrigin;
    float dx=fmaxf(0,fabsf(c.x-p.x)-r.x*fabsf(m.m0)-r.y*fabsf(m.m4)-r.z*fabsf(m.m8));
    float dy=fmaxf(0,fabsf(c.y-p.y)-r.x*fabsf(m.m1)-r.y*fabsf(m.m5)-r.z*fabsf(m.m9));
    float dz=fmaxf(0,fabsf(c.z-p.z)-r.x*fabsf(m.m2)-r.y*fabsf(m.m6)-r.z*fabsf(m.m10));
    float reach=a->local_reach+.001f+.000002f*(fabsf(p.x)+fabsf(p.y)+fabsf(p.z)+a->local_reach);
    return dx*dx+dy*dy+dz*dz>reach*reach;
}

#include "terrain_draw.h"
#include "instance_stream.h"

static Matrix transform(V x,V y,V z,V scale,V angle) {
    Matrix local=MatrixMultiply(MatrixScale(F(scale),F(scale),F(scale)),MatrixRotateY(F(angle)));
    return MatrixMultiply(local,MatrixTranslate(F(x),F(y),F(z)));
}
static Instances *instance_group(Assets *a,V group) {
    int i=I(group);
    if(i<0 || i>=65536) { w_raise(w_string("Invalid instance group")); return NULL; }
    if(i>=a->group_capacity) {
        int n=16;
        while(n<=i) n*=2;
        a->groups=grow_buffer(a->groups,n,sizeof(Instances));
        memset(a->groups+a->group_capacity,0,(n-a->group_capacity)*sizeof(Instances));
        a->group_capacity=n;
    }
    return &a->groups[i];
}
V w_tu_retire(V handle,V group) {
    Instances *g=instance_group(assets(handle),group);
    MemFree(g->local);
    MemFree(g->visible);
    *g=(Instances){0};
    return W_NIL;
}

// Apply the shared local pose before each placement and the group parent.
static Matrix instance_world(Instances *g,int k,Matrix parent) {
    Matrix local=g->posed ? MatrixMultiply(g->pose,g->local[k]) : g->local[k];
    return MatrixMultiply(local,parent);
}

#include "snapshot.h"
#include "air_links.h"
static Vector3 glass_filter(V optics) {
    if(!w_is_array(optics) || w_as_array(optics)->size!=5) return (Vector3){0};
    return P(w_array_get(optics,w_int(0)),w_array_get(optics,w_int(1)),w_array_get(optics,w_int(2)));
}
#include "air_coverage.h"
V w_tu_pose(V handle,V group,V x,V y,V z,V ax,V ay,V az,V angle) {
    Instances *g=instance_group(assets(handle),group);
    Matrix rotation=MatrixRotate(P(ax,ay,az),F(angle));
    Matrix offset=MatrixMultiply(MatrixTranslate(-F(x),-F(y),-F(z)),rotation);
    g->pose=MatrixMultiply(offset,MatrixTranslate(F(x),F(y),F(z)));
    g->posed=F(angle)!=0;
    return W_NIL;
}
static BoundingBox posed_bounds(Geometry *geo,Batch *batch,const Palette *pose) {
    if(!geo) return pose && batch->skin ? skin_bounds(batch->skin,pose) : batch->bounds;
    if(!pose || !geo->skins) return geo->bounds;
    BoundingBox box={0};
    for(int j=0;j<geo->model.meshCount;j++) {
        BoundingBox part=geo->skins[j] ? skin_bounds(geo->skins[j],pose) : GetMeshBoundingBox(geo->model.meshes[j]);
        extend(&box,part.min,j==0);
        extend(&box,part.max,false);
    }
    return box;
}

V w_tu_bounds(V handle,V group,V index,V id,V imported,V x,V y,V z,V scale,V angle,V palette,V shader) {
    Assets *a=assets(handle);
    Instances *g=I(group)<0 ? NULL : instance_group(a,group);
    int k=I(index), i=imported==W_TRUE ? slot(id) : I(id);
    if(k<0 || k>=(g ? g->count : 1)) {
        w_raise(w_string("Invalid instance index")); return W_NIL;
    }
    Geometry *geo=imported==W_TRUE ? &a->models[i] : NULL;
    if(geo ? !geo->model.meshCount : i<0 || i>=a->count || !a->batches[i].mesh.vertexCount) return W_NIL;
    Palette pose;
    if(palette!=W_NIL && !read_palette(&pose,palette)) { w_raise(w_string("Invalid pose")); return W_NIL; }
    BoundingBox b=posed_bounds(geo,geo ? NULL : &a->batches[i],palette==W_NIL ? NULL : &pose);
    b=deformed_bounds(b,a->deformation[slot(shader)].margin);
    Matrix world=transform(x,y,z,scale,angle);
    if(g) world=instance_world(g,k,world);
    if(geo) world=MatrixMultiply(geo->model.transform,world);
    BoundingBox result={0};
    for(int j=0;j<8;j++) {
        Vector3 p={j&1 ? b.max.x : b.min.x,j&2 ? b.max.y : b.min.y,j&4 ? b.max.z : b.min.z};
        extend(&result,Vector3Transform(p,world),j==0);
    }
    return bounds_array(result);
}

// Selection is shared by the light, color and hit passes. Never compact
// local matrices here, since the caller looks up the original hit index.
static const unsigned char *selected_levels(V choices,Instances *g,V level) {
    if(choices==W_NIL) return NULL;
    unsigned n=0;
    const unsigned char *data=tex_bytes(choices,&n);
    if(!data || n!=(unsigned)(g ? g->count : 1) || I(level)<0 || I(level)>=8)
        w_raise(w_string("Invalid detail selection"));
    return data;
}

#include "ray_index.h"

// Intersect only instances whose local box contains a segment of the ray.
// A hit on a hidden face behind the terrain must not capture the click.
V w_tu_hit(V handle,V group,V id,V imported,V x,V y,V z,V scale,V angle,
           V ox,V oz,V dx,V dz,V top,V limit,V palette,V choices,V level) {
    Assets *a=assets(handle);
    Instances *g=I(group)<0 ? NULL : instance_group(a,group);
    float *height=g ? &g->hitY : &a->single_hit;
    bool model=imported==W_TRUE;
    int i=model ? slot(id) : I(id);
    if(!model && (i<0 || i>=a->count || !a->batches[i].mesh.vertices)) return w_int(-1);
    Model m=model ? a->models[i].model : (Model){0};
    Palette pose;
    if(palette!=W_NIL && !read_palette(&pose,palette)) { w_raise(w_string("Invalid pose")); return W_NIL; }
    Geometry *geo=model ? &a->models[i] : NULL;
    BoundingBox box=posed_bounds(geo,model ? NULL : &a->batches[i],palette==W_NIL ? NULL : &pose);
    Matrix parent=transform(x,y,z,scale,angle);
    Ray ray={{F(ox)+F(dx)*F(top),F(top),F(oz)+F(dz)*F(top)},
             Vector3Normalize((Vector3){-F(dx),-1,-F(dz)})};
    *height=F(limit);
    int found=-1;
    const unsigned char *selected=selected_levels(choices,g,level);
    for(int k=0;k<(g ? g->count : 1);k++) {
        if(selected && selected[k]!=I(level)) continue;
        Matrix world=g ? instance_world(g,k,parent) : parent;
        if(model) world=MatrixMultiply(m.transform,world);
        Matrix inverse=MatrixInvert(world);
        Ray local={.position=Vector3Transform(ray.position,inverse)};
        inverse.m12=inverse.m13=inverse.m14=0;
        local.direction=Vector3Normalize(Vector3Transform(ray.direction,inverse));
        if(!GetRayCollisionBox(local,box).hit) continue;
        for(int j=0;j<(model ? m.meshCount : 1);j++) {
            Mesh mesh=model ? m.meshes[j] : a->batches[i].mesh;
            Skin *skin=model ? (geo->skins ? geo->skins[j] : NULL) : a->batches[i].skin;
            if(skin && palette!=W_NIL) {
                if(pose.count<skin->count) { w_raise(w_string("Pose is missing joints")); return W_NIL; }
                skin_positions(skin,&pose,&mesh,position_scratch(a,mesh.vertexCount));
                mesh.vertices=a->pick_buffer;
                mesh.animVertices=NULL;
            }
            RayCollision hit=GetRayCollisionMesh(ray,mesh,world);
            if(hit.hit && hit.point.y>*height) {
                found=k;
                *height=hit.point.y;
            }
        }
    }
    return w_int(found);
}
V w_tu_hit_height(V handle,V group) {
    Assets *a=assets(handle);
    return w_float(I(group)<0 ? a->single_hit : instance_group(a,group)->hitY);
}
V w_tu_clear_instances(V handle,V group) {
    Instances *g=instance_group(assets(handle),group);
    g->count=0;
    g->posed=false;
    return W_NIL;
}
static void reserve_instances(Instances *g,int count) {
    if(count>1048576) { w_raise(w_string("Too many instances")); return; }
    if(count>g->capacity) {
        int n=g->capacity ? g->capacity : 16;
        while(n<count) n*=2;
        g->local=grow_buffer(g->local,n,sizeof(Matrix));
        g->visible=grow_buffer(g->visible,n,sizeof(Matrix));
        g->capacity=n;
    }
}
V w_tu_instance(V handle,V group,V x,V y,V z,V scale,V angle) {
    Instances *g=instance_group(assets(handle),group);
    reserve_instances(g,g->count+1);
    g->local[g->count++]=transform(x,y,z,scale,angle);
    return w_int(g->count);
}
// Keep the same order as a fresh chart build. Only the local matrices
// persist across draws. The visible subset is recomputed by culling.
V w_tu_insert_instance(V handle,V group,V index,V x,V y,V z,V scale,V angle) {
    Instances *g=instance_group(assets(handle),group);
    int k=I(index);
    if(k<0 || k>g->count) {
        w_raise(w_string("Invalid insertion index")); return W_NIL;
    }
    reserve_instances(g,g->count+1);
    memmove(g->local+k+1,g->local+k,(g->count-k)*sizeof(Matrix));
    g->local[k]=transform(x,y,z,scale,angle);
    return w_int(++g->count);
}
V w_tu_replace_instance(V handle,V group,V index,V x,V y,V z,V scale,V angle) {
    Instances *g=instance_group(assets(handle),group);
    int k=I(index);
    if(k<0 || k>=g->count) {
        w_raise(w_string("Invalid instance index")); return W_NIL;
    }
    g->local[k]=transform(x,y,z,scale,angle);
    return W_NIL;
}

// A page keeps the matrix bytes in Tungsten-owned memory. No scene or
// vertex buffer pointers survive in the packed placement list.
V w_tu_pack_instances(V points) {
    if(!w_is_array(points) || w_as_array(points)->size>1048576) {
        w_raise(w_string("Invalid placement list")); return W_NIL;
    }
    int n=w_as_array(points)->size;
    V result=w_bytes_new(n*sizeof(Matrix));
    for(int i=0;i<n;i++) {
        V p=w_array_get(points,w_int(i));
        if(!w_is_array(p) || w_as_array(p)->size!=5) {
            w_raise(w_string("Invalid placement")); return W_NIL;
        }
        Matrix m=transform(w_array_get(p,w_int(0)),w_array_get(p,w_int(1)),
                           w_array_get(p,w_int(2)),w_array_get(p,w_int(3)),w_array_get(p,w_int(4)));
        memcpy((unsigned char *)w_as_array(result)->slots+i*sizeof m,&m,sizeof m);
    }
    return result;
}

V w_tu_static_instances(V handle,V group,V parts) {
    Instances *g=instance_group(assets(handle),group);
    if(!w_is_array(parts) || w_as_array(parts)->size>4096) {
        w_raise(w_string("Invalid placement pages")); return W_NIL;
    }
    int n=w_as_array(parts)->size, count=0;
    for(int i=0;i<n;i++) {
        V b=w_array_get(parts,w_int(i));
        if(!w_is_bytes(b) || w_as_array(b)->size%sizeof(Matrix) ||
           w_as_array(b)->size/sizeof(Matrix)>1048576-count) {
            w_raise(w_string("Invalid placement page")); return W_NIL;
        }
        count+=w_as_array(b)->size/sizeof(Matrix);
    }
    reserve_instances(g,count);
    g->posed=false;
    g->count=0;
    for(int i=0;i<n;i++) {
        WArray *b=w_as_array(w_array_get(parts,w_int(i)));
        if(b->size) memcpy(g->local+g->count,(unsigned char *)b->slots+b->start,b->size);
        g->count+=b->size/sizeof(Matrix);
    }
    return w_int(g->count);
}

// Cull a procedural mesh's cells against the active view. Adjacent
// visible vertex ranges merge without reordering any coincident surfaces.
static int cell_ranges(Assets *a,const Batch *batch,Matrix world,int *count,int *alpha,int *shared) {
    Matrix clip=MatrixMultiply(world,passVP);
    if(batch->segment_count>a->range_capacity) {
        a->ranges=grow_buffer(a->ranges,batch->segment_count,2*sizeof(int));
        a->offsets=grow_buffer(a->offsets,batch->segment_count,sizeof(void *));
        a->range_capacity=batch->segment_count;
    }
    int *first=a->ranges,*sizes=first+a->range_capacity;
    int n=0, vertices=0;
    for(int j=0;j<batch->segment_count;j++) {
        Segment part=batch->segments[j];
        if(outside_clip(part.bounds,clip)) continue;
        if(a->local_sphere && beyond_lamp(a,part.bounds,world)) continue;
        if(a->trace_bit && (unsigned)part.cell<(unsigned)a->trace_size)
            a->trace[part.cell]|=a->trace_bit;
        int size=part.end-part.first;
        *shared+=part.shared;
        if(part.min_alpha<*alpha) *alpha=part.min_alpha;
        vertices+=size;
        if(n && first[n-1]+sizes[n-1]==part.first) sizes[n-1]+=size;
        else {
            first[n]=part.first;
            sizes[n++]=size;
        }
    }
    *count=n;
    return vertices/3;
}

static void draw_segments(Assets *a,Primitive p) {
    if(!p.ranges) {
        rlDrawVertexArray(0,p.mesh->vertexCount);
        return;
    }
    int *sizes=a->ranges+a->range_capacity;
    if(p.ranges==1) rlDrawVertexArray(a->ranges[0],sizes[0]);
    else glMultiDrawArrays(GL_TRIANGLES,a->ranges,sizes,p.ranges);
}

static void end_cells(Assets *a) {
    CellRun *r=&a->run;
    if(!r->shader.id) return;
    unbind_ranges(r->shader,r->depth);
    r->shader.id=0;
}

// With either stock albedo mix rule, even a fully transparent sample
// leaves at least vertex alpha * (1 - strength). Keep marginal cutouts.
static bool solid_coverage(Primitive p,int alpha) {
    if(p.layer.mode==OPAQUE) return true;
    float strength=p.textures && p.textures[0].id ? p.detail.y : 0;
    return strength>=0 && strength<=1 && (alpha/255.f)*(1-strength)>p.layer.cutoff+.0001f;
}

// In land.fs a fading fragment must be within .66 scale units of
// the projected segment [.18,.81]. Its view-plane footprint therefore
// fits inside a circle of radius .975 about the segment midpoint.
// Reject the fast path if any instance's box touches either footprint.
static bool clear_of_subjects(Assets *a,Primitive p,BoundingBox box,const Matrix *world,int count) {
    if(a->subjects[0].w<=0 || (p.flags&2048)) return true;
    if(p.pages || p.palette>=0 || (p.flags&8192)) return false;
    Vector3 mid=Vector3Scale(Vector3Add(box.max,box.min),.5f);
    Vector3 r=Vector3Scale(Vector3Subtract(box.max,box.min),.5f);
    for(int j=0;j<2;j++) {
        Vector4 actor=a->subjects[j];
        if(actor.w<=0) continue;
        Vector3 q=Vector3Transform((Vector3){actor.x,actor.y+.495f*actor.w,actor.z},a->coverage_view);
        float reach=actor.w+.002f;
        for(int k=0;k<count;k++) {
            Matrix m=MatrixMultiply(world[k],a->coverage_view);
            Vector3 c=Vector3Transform(mid,m);
            if(fabsf(c.x-q.x)>reach+r.x*fabsf(m.m0)+r.y*fabsf(m.m4)+r.z*fabsf(m.m8)) continue;
            if(fabsf(c.y-q.y)>reach+r.x*fabsf(m.m1)+r.y*fabsf(m.m5)+r.z*fabsf(m.m9)) continue;
            return false;
        }
    }
    return true;
}

static void draw_solid_depth(Assets *a,Primitive p,Matrix world,Batch *b,int shared) {
    CellRun *r=&a->run;
    const SolidDepth *variant=a->solid_depth;
    Shader s=variant->shader;
    if(r->shader.id!=s.id || memcmp(&r->world,&world,sizeof(Matrix))) {
        end_cells(a);
        rlEnableShader(s.id);
        Matrix mv=MatrixMultiply(world,rlGetMatrixModelview());
        rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_MVP],MatrixMultiply(mv,rlGetMatrixProjection()));
        rlSetUniformMatrix(s.locs[SHADER_LOC_MATRIX_MODEL],world);
        rlSetUniform(variant->time,&a->shadow_seconds,RL_SHADER_UNIFORM_FLOAT,1);
        if(variant==&a->local_program) {
            rlSetUniform(variant->origin,&a->localOrigin,RL_SHADER_UNIFORM_VEC4,1);
            rlSetUniform(variant->radius,&a->localRadius,RL_SHADER_UNIFORM_FLOAT,1);
        }
        r->shader=s;
        r->world=world;
        r->depth=true;
    } else a->reused++;
    rlSetUniform(variant->flags,&p.flags,RL_SHADER_UNIFORM_INT,1);
    rlEnableVertexArray(b->sun_vao);
    a->shared_corners+=shared;
    if(!p.ranges) glDrawElements(GL_TRIANGLES,p.mesh->vertexCount,GL_UNSIGNED_SHORT,NULL);
    else {
        for(int i=0;i<p.ranges;i++)
            a->offsets[i]=(const void *)(uintptr_t)(a->ranges[i]*sizeof(uint16_t));
        int *sizes=a->ranges+a->range_capacity;
        if(p.ranges==1) glDrawElements(GL_TRIANGLES,sizes[0],GL_UNSIGNED_SHORT,a->offsets[0]);
        else glMultiDrawElements(GL_TRIANGLES,sizes,GL_UNSIGNED_SHORT,a->offsets,p.ranges);
    }
    a->solid_calls++;
    a->calls++;
}

// The resolved material always supplies a texture (at least white) for
// each active sampler. Only the first six can change within one view.
static void stream_cells(Assets *a,Primitive p,Material mat,Matrix world,bool depth) {
    CellRun *r=&a->run;
    bool resume=r->shader.id!=0;
    if(!resume) {
        bind_ranges(mat,world,depth);
        r->shader=mat.shader;
        r->world=world;
        r->depth=depth;
    } else a->reused++;
    for(int i=0;i<(depth ? 1 : CHANNELS);i++) {
        unsigned int id=mat.maps[i].texture.id;
        if(resume && r->maps[i]!=id && mat.shader.locs[SHADER_LOC_MAP_ALBEDO+i]>=0) {
            rlActiveTextureSlot(i);
            rlEnableTexture(id);
        }
        r->maps[i]=id;
    }
    rlEnableVertexArray(p.mesh->vaoId);
    draw_segments(a,p);
}

static void draw_cell_ranges(Assets *a,Primitive p,Material mat,Matrix world,bool depth) {
    bind_ranges(mat,world,depth);
    rlEnableVertexArray(p.mesh->vaoId);
    draw_segments(a,p);
    if(a->slice_view) a->slice_program=mat.shader;
    else unbind_ranges(mat.shader,depth);
}

// Bind a primitive only when it actually draws. The transparent pass can
// reorder two copies of the same model using different shaders and maps.
static void submit(Assets *a, Primitive p, Matrix *world, int count, bool depth) {
    if(a->run.shader.id && (!p.reuse || a->run.shader.id!=p.shader.id ||
       memcmp(&a->run.world,world,sizeof(Matrix)))) end_cells(a);
    if(a->slice_view) {
        select_view(a);
        // A segmented draw always uses one non-instanced world matrix.
        // The capture view matrix is identity for every atlas rectangle.
        if(a->slice_program.id) {
            Matrix projection=a->slice_view->projection;
            int *loc=a->slice_program.locs;
            rlSetUniformMatrix(loc[SHADER_LOC_MATRIX_PROJECTION],projection);
            rlSetUniformMatrix(loc[SHADER_LOC_MATRIX_MVP],MatrixMultiply(*world,projection));
            draw_segments(a,p);
            a->calls++;
            return;
        }
    }
    if(a->volume.slice) a->volume.material_binds++;
    Shader s=p.shader;
    Material mat=*p.material;
    MaterialMap *maps=mat.maps;
    MaterialMap saved[MATERIAL_MAP_BRDF+1];
    memcpy(saved,maps,sizeof saved);
    mat.shader=s;
    const DrawUniforms *u=p.uniforms;
    if(!a->run.shader.id) rlEnableShader(s.id);
    if(p.deformer) {
        Deformation *d=&a->deformation[p.deformer];
        rlSetUniform(u->deformation,&d->controls,RL_SHADER_UNIFORM_VEC4,1);
        if(depth) {
            rlSetUniform(u->time,&a->deformTime,RL_SHADER_UNIFORM_FLOAT,1);
            rlSetUniform(u->origin,&a->localOrigin,RL_SHADER_UNIFORM_VEC4,1);
            rlSetUniform(u->radius,&a->localRadius,RL_SHADER_UNIFORM_FLOAT,1);
        }
    }
    if(a->volume.slice) {
        p.layer.two_sided=true;
        rlSetUniform(u->side,&a->volume.slice,RL_SHADER_UNIFORM_FLOAT,1);
        float noon=0;
        rlSetUniform(u->time,&noon,RL_SHADER_UNIFORM_FLOAT,1);
    }
    int skinned=p.palette>=0;
    rlSetUniform(u->skin,&skinned,RL_SHADER_UNIFORM_INT,1);
    if(skinned) {
        Palette *pose=a->palettes+p.palette;
        rlSetUniform(u->joints,pose->joint,RL_SHADER_UNIFORM_VEC4,3*pose->count);
    }
    int instanced=a->instancing && (count>1 || p.keep_instancing) && s.locs[SHADER_LOC_VERTEX_INSTANCETRANSFORM]>=0;
    rlSetUniform(u->instances,&instanced,RL_SHADER_UNIFORM_INT,1);
    rlSetUniform(u->detail,&p.detail,RL_SHADER_UNIFORM_VEC2,1);
    int flags=p.flags;
    Texture2D white=base.maps[MATERIAL_MAP_ALBEDO].texture;
    if(flags&256) maps[MATERIAL_MAP_ALBEDO].color=WHITE;
    for(int k=0;k<(depth ? 1 : CHANNELS);k++) {
        if(flags&256) maps[k].texture=(Texture2D){0};
        if(p.textures && p.textures[k].id) {
            maps[k].texture=p.textures[k];
            if(k==MATERIAL_MAP_METALNESS) p.layer.mr.x=1;
            if(k==MATERIAL_MAP_ROUGHNESS) p.layer.mr.y=1;
            if(k==MATERIAL_MAP_EMISSION) p.layer.emission=(Vector3){1,1,1};
        }
        if(k==MATERIAL_MAP_NORMAL && maps[k].texture.format==TU_BLOCK_FORMAT+5)
            flags|=4096;
        if(maps[k].texture.id && maps[k].texture.id!=rlGetTextureIdDefault())
            flags|=1<<k;
        else if(s.locs[SHADER_LOC_MAP_ALBEDO+k]>=0)
            maps[k].texture=white;
    }
    Vector4 coverage={p.layer.mode,p.layer.cutoff,p.layer.normal_scale,p.layer.occlusion};
    rlSetUniform(u->flags,&flags,RL_SHADER_UNIFORM_INT,1);
    if(u->double_sided>=0) {
        int sided=p.layer.two_sided;
        rlSetUniform(u->double_sided,&sided,RL_SHADER_UNIFORM_INT,1);
    }
    rlSetUniform(u->coverage,&coverage,RL_SHADER_UNIFORM_VEC4,1);
    rlSetUniform(u->color,&p.layer.color,RL_SHADER_UNIFORM_VEC4,1);
    if(!depth || p.layer.mode==BLEND) {
        rlSetUniform(u->opacity,&p.opacity,RL_SHADER_UNIFORM_FLOAT,1);
        if(p.layer.mode==BLEND) {
            rlSetUniform(u->absorption,&p.absorption,RL_SHADER_UNIFORM_VEC3,1);
            rlSetUniform(u->slab,&p.slab,RL_SHADER_UNIFORM_VEC2,1);
        }
    }
    if(!depth) {
        maps[MATERIAL_MAP_HEIGHT].texture=shadow.texture;
        if(u->ray_tree>=0) {
            Texture2D map=white;
            if(a->rays && ray_map(a->rays)) map.id=ray_map(a->rays);
            maps[MATERIAL_MAP_BRDF].texture=map;
        } else if(s.locs[SHADER_LOC_MAP_BRDF]>=0)
            maps[MATERIAL_MAP_BRDF].texture=a->targets[0].texture.id ? a->targets[0].texture : white;
        rlSetUniform(u->mr,&p.layer.mr,RL_SHADER_UNIFORM_VEC2,1);
        rlSetUniform(u->emission,&p.layer.emission,RL_SHADER_UNIFORM_VEC3,1);
    }
    // For a closed translucent shell draw its far wall before its near one.
    bool shell=!depth && p.layer.two_sided && p.layer.mode==BLEND && !a->glass.enabled;
    if(shell) {
        rlSetCullFace(RL_CULL_FACE_FRONT);
        DrawMesh(*p.mesh,mat,*world);
        a->calls++;
        rlSetCullFace(RL_CULL_FACE_BACK);
    } else if(p.layer.two_sided) rlDisableBackfaceCulling();
    if(p.pages) a->calls+=draw_pages(p.pages,mat,*world,depth,u->detail,p.detail);
    else if(p.reuse) stream_cells(a,p,mat,*world,depth);
    else if(p.ranges) draw_cell_ranges(a,p,mat,*world,depth);
    else if(instanced) {
        if(!draw_instances(a,p.mesh,mat,world,count,depth))
            DrawMeshInstanced(*p.mesh,mat,world,count);
    } else for(int k=0;k<count;k++) DrawMesh(*p.mesh,mat,world[k]);
    if(p.layer.two_sided && !shell && !a->slice_program.id) rlEnableBackfaceCulling();
    if(!p.pages) a->calls+=instanced ? 1 : count;
    memcpy(maps,saved,sizeof saved);
}

static int farthest_first(const void *left,const void *right) {
    const Transparent *a=left,*b=right;
    if(a->distance!=b->distance) return a->distance>b->distance ? -1 : 1;
    return a->order-b->order;
}

static void enqueue(Assets *a, Primitive p, Vector3 center, Matrix world,BoundingBox bounds) {
    if(a->queued==a->queue_capacity) {
        if(a->queued>=1048576) { w_raise(w_string("Transparent draw limit")); return; }
        int n=a->queued ? a->queued*2 : 32;
        a->transparent=grow_buffer(a->transparent,n,sizeof(Transparent));
        a->queue_capacity=n;
    }
    Vector3 offset=Vector3Subtract(Vector3Transform(center,world),camera.position);
    float distance=Vector3DotProduct(offset,Vector3Subtract(camera.target,camera.position));
    a->transparent[a->queued]=(Transparent){p,world,distance,a->queued,bounds};
    a->queued++;
}

#include "glass.h"
#include "caustic.h"

static void blend_layers(V handle,Assets *a,Vector3 scale) {
    if(a->watch_blends) capture_opaque(handle,a);
    if(a->glass.enabled) {
        if(!draw_glass(a,scale)) w_raise(w_string("Cannot render glass layers"));
        return;
    }
    rlDisableDepthMask();
    for(int k=0;k<a->queued;k++) {
        Transparent *t=&a->transparent[k];
        if(a->air_layers)
            SetShaderValue(t->draw.shader,t->draw.uniforms->layer_scale,&scale,SHADER_UNIFORM_VEC3);
        rlSetBlendMode(t->draw.layer.mode==ADDITIVE ? RL_BLEND_ADDITIVE : RL_BLEND_ALPHA);
        submit(a,t->draw,&t->world,1,false);
        if(a->air_layers)
            SetShaderValue(t->draw.shader,t->draw.uniforms->layer_scale,&(Vector3){0},SHADER_UNIFORM_VEC3);
    }
    rlSetBlendMode(RL_BLEND_ALPHA);
    rlEnableDepthMask();
}

V w_tu_peel_pixels(V handle,V copy) {
    Glass *g=&assets(handle)->glass;
    return w_int(copy==W_TRUE ? g->copied : g->pixels);
}
V w_tu_transparent(V handle,V allow_layers,V layers,V crop,V primary,V ordered,V weighted,V room) {
    Assets *a=assets(handle);
    end_cells(a);
    a->glass.pixels=a->glass.copied=0;
    if(primary==W_TRUE && a->caustic[0].apply && a->targets[1].id &&
       rlGetActiveFramebuffer()==a->targets[1].id) receive_caustic(a);
    if(!a->queued) return w_int(0);
    bool peel=primary==W_TRUE && a->glass.program && a->targets[1].id &&
              rlGetActiveFramebuffer()==a->targets[1].id;
    bool glass=ordered==W_TRUE || weighted==W_TRUE;
    // Preserve the sort order of mixed queues. Defer the entire set
    // only if every shader can sample the integrated camera volume.
    bool requested=false,compatible=allow_layers==W_TRUE;
    for(int k=0;(compatible || peel) && k<a->queued;k++) {
        Primitive p=a->transparent[k].draw;
        requested|=(p.flags&262144)!=0;
        compatible&=p.layer.mode==BLEND && p.uniforms->layer_scale>=0;
        peel&=p.layer.mode==BLEND && p.uniforms->peel>=0;
        glass|=p.slab.x>0;
    }
    a->glass.enabled=peel && glass;
    a->glass.weighted=weighted==W_TRUE;
    a->glass.layers=a->glass.weighted ? 1 : I(layers);
    a->glass.wide=room==W_TRUE;
    a->glass.room=a->glass.wide && a->reflection.enabled && a->reflection.ready;
    a->glass.crop=crop==W_TRUE;
    if(!a->glass.enabled) qsort(a->transparent,a->queued,sizeof(Transparent),farthest_first);
    if(compatible && requested) {
        a->air_layers=true;
        a->layer_view=rlGetMatrixModelview();
        a->layer_projection=rlGetMatrixProjection();
    } else blend_layers(handle,a,(Vector3){0});
    return w_int(a->queued);
}

V w_tu_finish_layers(V handle,V reach) {
    Assets *a=assets(handle);
    if(!a->air_layers) return W_TRUE;
    RenderTexture2D target=a->targets[8];
    Texture2D depth=a->targets[1].depth;
    if(rlGetActiveFramebuffer()!=target.id || !a->targets[9].id || !depth.id ||
       depth.width!=target.texture.width || depth.height!=target.texture.height || F(reach)<=0) return W_FALSE;
    rlDrawRenderBatchActive();
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,depth.id,0);
    bool ready=glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    if(ready) {
        BeginMode3D(camera);
        rlSetMatrixModelview(a->layer_view);
        rlSetMatrixProjection(a->layer_projection);
        lighting_maps(a);
        rlActiveTextureSlot(9);
        rlEnableTexture(a->targets[9].texture.id);
        rlActiveTextureSlot(0);
        blend_layers(handle,a,(Vector3){1.f/depth.width,1.f/depth.height,1.f/F(reach)});
        unbind_lighting();
        EndMode3D();
    }
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,0,0);
    return YES(ready);
}

static int64_t draw_command(Assets *a,const DrawCommand *cmd,const unsigned char *selected,int level);

static V replay_draws(Assets *a) {
    int64_t triangles=0;
    for(int j=0;j<a->command_count;j++) triangles+=draw_command(a,a->commands+j,NULL,0);
    return w_int(triangles);
}

#include "surface_draw.h"
#include "motion.h"

V w_tu_draw(V handle,V id,V shader,V texture,V imported,V x,V y,V z,V scale,V angle,V depth,V culling,V tiling,V strength,V group,V surface,V mode,V cutoff,V sided,V opacity,V palette,V choices,V level,V motion_id,V page_cut,V optics) {
    Assets *a=assets(handle);
    bool model=imported==W_TRUE;
    int i=model ? slot(id) : I(id);
    if(!model && (i<0 || i>=a->count || !a->batches[i].mesh.vertexCount)) return w_int(0);
    PageBuffer *pages=model ? NULL : a->batches[i].pages;
    int cut=pages ? I(page_cut) : 0;
    if(pages && (cut<0 || cut>=pages->cut_count)) {
        w_raise(w_string("Missing placement cut")); return W_NIL;
    }
    // Packed heightfields already hold world positions. The page selection
    // changes over time, but there is no rigid motion to replay for TAA.
    if(pages && (I(group)>=0 || palette!=W_NIL || choices!=W_NIL || I(mode)!=OPAQUE ||
                 (!pages->bytes && (F(x) || F(y) || F(z) || F(scale)!=1 || F(angle))))) {
        w_raise(w_string("Page buffers require one opaque node and static heightfields"));
        return W_NIL;
    }
    Geometry *geo=model ? &a->models[i] : NULL;
    Model *m=model ? &geo->model : NULL;
    if(model && !m->meshCount) return w_int(0);
    Instances *g=I(group)<0 ? NULL : instance_group(a,group);
    // Transparent commands outlive this call. Keep a palette index so a
    // growing frame allocation cannot invalidate an earlier command.
    int index=-1;
    Palette *pose=NULL;
    if(palette!=W_NIL) {
        if(a->pose_count==a->pose_capacity) {
            int n=a->pose_capacity ? a->pose_capacity*2 : 4;
            a->palettes=grow_buffer(a->palettes,n,sizeof(Palette));
            a->pose_capacity=n;
        }
        index=a->pose_count++;
        pose=a->palettes+index;
        if(!read_palette(pose,palette)) { w_raise(w_string("Invalid pose")); return W_NIL; }
    }
    int shader_id=slot(shader);
    Deformation *d=&a->deformation[shader_id];
    bool deformed=d->revision!=0;
    if(deformed && pages && !pages->bytes) {
        w_raise(w_string("Packed terrain cannot use vertex deformation")); return W_NIL;
    }
    int pass=depth==W_TRUE ? 0 : shader_id;
    bool custom_depth=depth==W_TRUE && deformed;
    Shader program=custom_depth ? d->shadow : a->shaders[pass];
    if(!program.id) { w_raise(w_string("Missing shader")); return W_NIL; }
    DrawCommand cmd={
        .primitive={.shader=program,.uniforms=custom_depth ? &d->depth : &a->uniforms[pass],.pages=pages,
            .deformer=deformed ? shader_id : 0,
            .textures=I(texture)<0 ? NULL : a->textures[slot(texture)],
            .detail={F(tiling),Clamp(F(strength),0,1)},.opacity=Clamp(F(opacity),0,1)},
        .parent=transform(x,y,z,scale,angle),
        .bounds=deformed_bounds(pages ? pages->cuts[cut].bounds : posed_bounds(geo,model ? NULL : &a->batches[i],pose),d->margin),
        .cut=cut,
        .slot=i,.group=I(group),.palette=index,.surface=I(surface),.mode=I(mode),.motion_id=I(motion_id),
        .cutoff=F(cutoff),.model=model,.depth=depth==W_TRUE,.culling=culling==W_TRUE,.two_sided=sided==W_TRUE
    };
    if(optics!=W_NIL && w_is_array(optics) && w_as_array(optics)->size==5) {
        cmd.primitive.absorption=glass_filter(optics);
        cmd.primitive.slab=XY(w_array_get(optics,w_int(3)),w_array_get(optics,w_int(4)));
    }
    if(a->recording) {
        if(choices!=W_NIL) { w_raise(w_string("Recorded passes require full detail")); return W_NIL; }
        if(a->command_count==a->command_capacity) {
            int n=a->command_capacity ? 2*a->command_capacity : 32;
            a->commands=grow_buffer(a->commands,n,sizeof(DrawCommand));
            a->command_capacity=n;
        }
        a->commands[a->command_count++]=cmd;
        return w_int(0);
    }
    return w_int(draw_command(a,&cmd,selected_levels(choices,g,level),I(level)));
}

static int64_t draw_command(Assets *a,const DrawCommand *cmd,const unsigned char *selected,int level) {
    if(a->volume.slice && cmd->primitive.uniforms->side<0) return 0;
    bool model=cmd->model;
    int i=cmd->slot;
    Geometry *geo=model ? &a->models[i] : NULL;
    Model *m=model ? &geo->model : NULL;
    Matrix parent=cmd->parent, single;
    Instances *g=cmd->group<0 ? NULL : &a->groups[cmd->group];
    Matrix *visible=g ? g->visible : &single;
    BoundingBox bounds=cmd->bounds;
    Motion *motion=a->motion;
    bool track=motion && motion->tracking && !cmd->depth &&
               (!cmd->primitive.pages || cmd->primitive.pages->bytes);
    int first=track ? motion->current.count : 0;
    int count=0,in_frustum=0;
    for(int k=0;k<(g ? g->count : 1);k++) {
        if(selected && selected[k]!=level) continue;
        Matrix world=g ? instance_world(g,k,parent) : parent;
        if(model) world=MatrixMultiply(m->transform,world);
        if(!cmd->culling || !outside(bounds,world)) {
            in_frustum++;
            if(cmd->culling && a->local_sphere && beyond_lamp(a,bounds,world)) continue;
            visible[count++]=world;
            if(track) track_transform(motion,cmd,k,world);
        }
    }
    if(!count) return 0;
    if(selected) a->placements[level]+=count;
    bool gltf=model && geo->layers && !(cmd->surface&256);
    Primitive p=cmd->primitive;
    // Instanced vertices multiply view-projection by a world position.
    // A lone draw uses a precomposed MVP. Keep the original evaluation
    // order when range culling leaves one survivor in an instance group.
    p.keep_instancing=count==1 && in_frustum>1;
    int64_t triangles=0;
    for(int j=0;j<(model ? m->meshCount : 1);j++) {
        p.mesh=model ? &m->meshes[j] : &a->batches[i].mesh;
        Skin *skin=model ? (geo->skins ? geo->skins[j] : NULL) : a->batches[i].skin;
        p.palette=skin ? cmd->palette : -1;
        if(!p.mesh->vertexCount) continue;
        int material=model ? m->meshMaterial[j] : 0;
        p.material=model ? &m->materials[material] : &base;
        p.flags=cmd->surface | (cmd->depth && a->rgb_shadows ? 524288 : 0) | (p.mesh->tangents ? 64 : 0) | (gltf ? 128 : 0);
        if(model && !p.mesh->normals) p.flags|=1024;
        p.layer=gltf ? geo->layers[material] : (Layer){
            .mode=MASK,.cutoff=.2f,.normal_scale=1,.occlusion=1,
            .color={1,1,1,1},.mr={1,1},.emission={1,1,1}
        };
        if(cmd->mode>=0) {
            p.layer.mode=cmd->mode;
            p.layer.cutoff=cmd->cutoff;
            p.layer.two_sided=cmd->two_sided;
        }
        int passes=1, submitted=p.mesh->triangleCount;
        if(p.pages) {
            submitted=visible_pages(p.pages,cmd->cut,visible[0],cmd->culling,a->deformation[p.deformer].margin);
            if(!submitted) continue;
        }
        if(cmd->depth && (cmd->surface&262144) && p.layer.mode==BLEND && p.opacity>0) {
            if(a->rgb_shadows) rlDisableDepthMask();
            // Give coincident sheets independent, stable threshold
            // sequences. The depth pass has no normal map scale.
            for(int k=0;k<count;k++) {
                p.layer.normal_scale=(float)((cmd->motion_id*65537u+j*257u+k)&0xffffffu);
                submit(a,p,visible+k,1,true);
            }
            if(a->rgb_shadows) rlEnableDepthMask();
        } else if(p.layer.mode>=BLEND) {
            if(cmd->depth || a->volume.slice) continue;
            Vector3 center=p.palette>=0 ? midpoint(skin_bounds(skin,a->palettes+p.palette)) : (model ? geo->centers[j] : midpoint(bounds));
            for(int k=0;k<count;k++) enqueue(a,p,center,visible[k],bounds);
            if(p.layer.two_sided && p.layer.mode==BLEND) passes=2;
        } else {
            bool filter=a->view_cells || a->segment_culling || (a->volume.slice && a->volume.cell_culling);
            int alpha=model ? 0 : a->batches[i].min_alpha;
            if(filter && cmd->culling && !model && !g && !p.deformer && !p.pages && !skin &&
               p.mesh->vaoId && a->batches[i].segment_count>1) {
                int shared=0;
                alpha=255;
                submitted=cell_ranges(a,&a->batches[i],visible[0],&p.ranges,&alpha,&shared);
                if(!submitted) continue;
                p.reuse=a->view_cells && !p.layer.two_sided;
                if((a->view_cells || a->solid_depth) && submitted==p.mesh->triangleCount) p.ranges=0;
                if(cmd->depth && a->solid_depth && !p.layer.two_sided && a->batches[i].sun_vao &&
                   p.shader.id==a->shaders[0].id && solid_coverage(p,alpha)) {
                    draw_solid_depth(a,p,visible[0],&a->batches[i],shared);
                    triangles+=submitted;
                    continue;
                }
                int variant=p.textures==NULL;
                if(a->volume.slice && a->volume.specialize && a->surface_program[variant].id &&
                   p.shader.id==a->shaders[1].id && p.palette<0 && !p.mesh->tangents) {
                    p.shader=a->surface_program[variant];
                    p.uniforms=&a->surface_uniforms[variant];
                    a->volume.specialized++;
                }
            } else if(a->trace_bit && !model) {
                Batch *batch=&a->batches[i];
                for(int k=0;k<batch->segment_count;k++) {
                    int cell=batch->segments[k].cell;
                    if((unsigned)cell<(unsigned)a->trace_size) a->trace[cell]|=a->trace_bit;
                }
            }
            // Eligibility belongs to this primitive. A glTF model can
            // have both opaque and cutout materials in the same command.
            Primitive surface=p;
            if(a->solid_camera && !cmd->depth && !a->volume.slice && !p.deformer &&
               p.shader.id==a->shaders[1].id &&
               (p.layer.mode==OPAQUE || (!model && !p.pages && solid_coverage(p,alpha))) &&
               clear_of_subjects(a,p,bounds,visible,count)) {
                surface.shader=a->camera_program;
                surface.uniforms=&a->camera_uniforms;
                a->solid_draws++;
                a->solid_triangles+=(int64_t)submitted*count;
            }
            submit(a,surface,visible,count,cmd->depth);
            if(track) track_mesh(a,p,first,count,!model && a->batches[i].wind && (p.flags&8192));
        }
        triangles+=(int64_t)submitted*count*passes;
    }
    return triangles;
}


#include "trace_scene.h"

V w_tu_dir(void) { return w_string(GetApplicationDirectory()); }
