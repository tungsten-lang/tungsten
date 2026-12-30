#pragma once
#include <stdbool.h>
#include <stdint.h>

// All GPU layouts have 16-byte rows. Vertex layout is the existing
// 36-byte PageVertex, followed optionally by uint16 triangle indices.
typedef struct {
    float eta,width;
    float tint[4], surface[4], filter[4]; // mirror, emission, tile, cutoff | transmission.rgb, opacity
} TUMaterial;
typedef struct {
    float eye[4], target[4], sun[4];
    uint32_t width,height,textures,samples;
} TUCamera;
typedef struct {
    float position[4],direction[4],intensity[4],radius[4];
} TULamp;
typedef struct {
    float position[4],direction[4],intensity[4],focus[4],gain[4];
} TUProjector;
typedef struct {
    float lower[4],upper[4]; // xyz bounds, extinction and scattering albedo
    uint32_t side,orders,beams,refract;
    TUProjector beam[4];
    float density[4]; // tiled offset and lattice size
} TUField;
typedef struct {
    float controls[4],time,reserved[3];
} TUJob;
typedef struct {
    int meshes,instances,triangles,builds,updates,maps;
    double gpu_ms,wait_ms;
    int deformed,refits,cells,photons,reused,shared,uploaded;
    int width,height,interactive; // actual presented frame, which can lag the request
    int specialized,samples;
    int shadowCapacity,shadowCount,shadowFallback;
} TUTraceStats;

#ifdef __APPLE__
// Orthographic triangle batches and a single ordered 2D overlay.
typedef struct { float x,y,u,v; uint8_t rgba[4]; int32_t font; } TUMapInk;
typedef struct { float view[4],orbit[4],light[4],extent[4]; } TUMapFrame;
typedef struct { int slot,casts; float x,y,z,scale,c,s; } TUMapPose;
typedef struct { double ms; int triangles,samples,uploads; bool cached,direct; } TUMapStats;
bool tu_map_available(void);
void *tu_map_new(const char *source);
void tu_map_close(void *ptr);
bool tu_map_font(void *ptr,int slot,int w,int h,const uint8_t *data);
bool tu_map_upload(void *ptr,int slot,int count,const float *xyz,const float *normal,const uint8_t *color);
const void *tu_map_draw(void *ptr,TUMapFrame frame,const TUMapPose *poses,int count,
                        const TUMapInk *ink,int vertices,bool window,TUMapStats *stats);
void tu_metal_pacing(bool active);
void tu_metal_film(bool enable);
bool tu_metal_pending(void);
bool tu_metal_read_film(uint8_t *rgba,int width,int height);
void tu_metal_present(void);
void tu_metal_hide(void);
bool tu_metal_available(void);
void *tu_metal_new(const char *source);
void tu_metal_close(void *context);
TUField *tu_metal_start(void *context,float time,unsigned shadowLimit);
bool tu_metal_density(void *context,const float *values,int side,uint64_t revision);
bool tu_metal_shader(void *context,int slot,const char *source);
void tu_metal_job(void *context,int slot,int node,const float controls[4]);
TUField *tu_metal_field(void *context);
bool tu_metal_mesh(void *context,uint64_t key,uint64_t revision);
void *tu_metal_allocate(void *context,uint64_t key,uint64_t revision,int vertices,int triangles,bool indexed);
bool tu_metal_texture(void *context,unsigned name,uint64_t revision);
void tu_metal_image(void *context,unsigned name,uint64_t revision,int w,int h,const void *rgba);
void tu_metal_instance(void *context,const float *matrix,unsigned mask,TUMaterial material,unsigned projection);
const void *tu_metal_render(void *context,TUCamera camera,const TULamp *lights,bool pipeline,bool interactive,TUTraceStats *stats);
#endif
