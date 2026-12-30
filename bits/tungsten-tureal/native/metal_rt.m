#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "metal_rt.h"
#include "metal_display.h"
#include "metal_map.h"

typedef MTLAccelerationStructureInstanceDescriptor Placement;
typedef struct {
    uint64_t vertices,indices,image;
    uint32_t projection,mask;
    uint64_t rest;
    TUMaterial material;
    float columns[3][4];
} Hit;
_Static_assert(sizeof(Hit)==144 && sizeof(TUField)==384 && sizeof(TUCamera)==64,"hardware.metal layout");

@interface TUShape : NSObject {
@public
    uint64_t revision,frame;
    NSUInteger index,count,offset,n;
    id<MTLBuffer> vertices,posed;
    id<MTLComputePipelineState> program;
    TUJob job;
    BOOL dirty;
    id<MTLAccelerationStructure> tree;
    MTLPrimitiveAccelerationStructureDescriptor *geometry;
    NSUInteger refitBytes;
}
@end
@implementation TUShape
@end

@interface TUImage : NSObject {
@public
    uint64_t revision,frame;
    BOOL needsMips;
    id<MTLTexture> texture;
}
@end
@implementation TUImage
@end

@interface TUFrame : NSObject {
@public
    TUOutput *output;
    id<CAMetalDrawable> drawable;
    id<MTLBuffer> placements,hits,lights,shadowDispatch;
    id<MTLCommandBuffer> submission;
    TUTraceStats stats;
    TUCamera camera;
    BOOL solidLight;
}
@end
@implementation TUFrame
@end

@interface TUTracer : NSObject {
@public
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLComputePipelineState> kernel,inject,scatter,photons,resolve,interactive,solidReference;
    id<MTLComputePipelineState> batched,shadow,resolveShadows,solidInject,solidPhotons;
    id<MTLBuffer> shadowJobs,partial;
    unsigned shadowLimit;
    BOOL simple;
    id<MTLTexture> air[3],caustic,density;
    uint64_t densityRevision;
    id<MTLBuffer> links,flux;
    id<MTLAccelerationStructure> scene;
    id<MTLBuffer> scratch;
    NSMutableDictionary<id,TUShape *> *shapes;
    NSMutableArray<id<MTLComputePipelineState>> *programs;
    id<MTLComputePipelineState> program;
    TUField field,priorField;
    int node;
    TUJob job;
    NSMutableDictionary<NSNumber *,TUImage *> *textures;
    NSMutableArray<TUShape *> *active;
    NSMutableArray<TUImage *> *maps;
    NSMutableData *placements,*hits;
    TUShape *shape;
    TUImage *map;
    TUFrame *current,*previous;
    TUDisplay *display;
    uint64_t frame;
    TUTraceStats stats;
    BOOL failed,queued,ready;
}
@end
@implementation TUTracer
@end

static TUTracer *tracer(void *context) { return (__bridge TUTracer *)context; }

bool tu_metal_available(void) {
    @autoreleasepool {
        if (@available(macOS 14.0,*)) {
            id<MTLDevice> d=MTLCreateSystemDefaultDevice();
            return d.supportsRaytracing && [d supportsFamily:MTLGPUFamilyApple9];
        }
        return false;
    }
}

void *tu_metal_new(const char *source) {
    @autoreleasepool {
        if (!tu_metal_available()) return NULL;
        TUTracer *t=[TUTracer new];
        t->device=MTLCreateSystemDefaultDevice();
        t->queue=[t->device newCommandQueue];
        NSError *err=nil;
        id<MTLLibrary> lib=[t->device newLibraryWithSource:[NSString stringWithUTF8String:source]
            options:nil error:&err];
        if(!lib || !t->queue) { NSLog(@"Tureal Metal library: %@",err); return NULL; }
        id<MTLComputePipelineState> pipelines[12];
        NSArray *names=@[@"trace_scene",@"inject_air",@"scatter_air",@"trace_photons",@"resolve_photons",@"trace_scene",@"trace_scene",
            @"trace_scene",@"trace_shadows",@"resolve_shadows",@"inject_air",@"trace_photons"];
        for(int i=0;i<12;i++) {
            id<MTLFunction> fn;
            if(i==0 || i==1 || i==3 || i>=5) {
                // Specialize once at scene creation. Toggling quality
                // never compiles a shader in the middle of a flight.
                MTLFunctionConstantValues *constants=[MTLFunctionConstantValues new];
                bool live=i==5,solid=i>=6,batch=i==7 || i==8;
                [constants setConstantValue:&batch type:MTLDataTypeBool atIndex:2];
                [constants setConstantValue:&solid type:MTLDataTypeBool atIndex:1];
                [constants setConstantValue:&live type:MTLDataTypeBool atIndex:0];
                fn=[lib newFunctionWithName:names[i] constantValues:constants error:&err];
            } else fn=[lib newFunctionWithName:names[i]];
            if(!fn || !(pipelines[i]=[t->device newComputePipelineStateWithFunction:fn error:&err])) {
                NSLog(@"Tureal Metal %@: %@",names[i],err);
                return NULL;
            }
        }
        t->kernel=pipelines[0];
        t->inject=pipelines[1];
        t->scatter=pipelines[2];
        t->photons=pipelines[3];
        t->resolve=pipelines[4];
        t->interactive=pipelines[5];
        t->solidReference=pipelines[6];
        t->batched=pipelines[7];
        t->shadow=pipelines[8];
        t->resolveShadows=pipelines[9];
        t->solidInject=pipelines[10];
        t->solidPhotons=pipelines[11];
        t->programs=[NSMutableArray array];
        t->shapes=[NSMutableDictionary dictionary];
        t->textures=[NSMutableDictionary dictionary];
        t->active=[NSMutableArray array];
        t->maps=[NSMutableArray array];
        t->hits=[NSMutableData data];
        t->placements=[NSMutableData data];
        t->display=[TUDisplay new];
        t->previous=[TUFrame new];
        t->current=[TUFrame new];
        return (__bridge_retained void *)t;
    }
}

void tu_metal_close(void *context) {
    @autoreleasepool {
        TUTracer *t=(__bridge_transfer TUTracer *)context;
        if(t) [t->previous->submission waitUntilCompleted];
    }
}

bool tu_metal_shader(void *context,int slot,const char *source) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        if(slot<=0 || slot>t->programs.count+1) return false;
        if(slot<=t->programs.count) return true;
        NSError *err=nil;
        id<MTLLibrary> lib=[t->device newLibraryWithSource:[NSString stringWithUTF8String:source] options:nil error:&err];
        id<MTLComputePipelineState> p=lib ? [t->device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"deform_mesh"] error:&err] : nil;
        if(!p) { NSLog(@"Tureal Metal deformation: %@",err); return false; }
        [t->programs addObject:p];
        return true;
    }
}

TUField *tu_metal_field(void *context) { return &tracer(context)->field; }

void tu_metal_job(void *context,int slot,int node,const float controls[4]) {
    TUTracer *t=tracer(context);
    t->program=slot ? t->programs[slot-1] : nil;
    if(slot) {
        t->node=node;
        memcpy(t->job.controls,controls,16);
    }
}

TUField *tu_metal_start(void *context,float time,unsigned shadowLimit) {
    TUTracer *t=tracer(context);
    t->frame++;
    t->shadowLimit=shadowLimit;
    t->failed=NO;
    t->stats=(TUTraceStats){0};
    // Let diagnostics compare both pipelines on the same acceleration
    // structure. A rebuild can break exact-distance ties differently.
    t->simple=getenv("TUREAL_GENERAL_TRACE")==NULL;
    [t->active removeAllObjects];
    [t->maps removeAllObjects];
    t->placements.length=t->hits.length=0;
    t->shape=nil;
    t->map=nil;
    t->job=(TUJob){.time=time};
    t->field=(TUField){0};
    return &t->field;
}

// A node's instances can share a deformed mesh. Distinct nodes can
// animate the same source independently, even with the same program.
static id shapeKey(TUTracer *t,uint64_t key) {
    return t->program ? [NSString stringWithFormat:@"%d/%llu",t->node,(unsigned long long)key] : @(key);
}

static void selectShape(TUTracer *t,TUShape *s) {
    t->shape=s;
    if(s->frame==t->frame) return;
    if(t->program) {
        s->dirty=s->program!=t->program || memcmp(&s->job,&t->job,sizeof(TUJob));
        s->program=t->program;
        s->job=t->job;
    }
    s->frame=t->frame;
    s->index=t->active.count;
    [t->active addObject:s];
}

bool tu_metal_mesh(void *context,uint64_t key,uint64_t rev) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        TUShape *s=t->shapes[shapeKey(t,key)];
        if(!s || s->revision!=rev) return false;
        selectShape(t,s);
        return true;
    }
}

void *tu_metal_allocate(void *context,uint64_t key,uint64_t rev,int n,int triangles,bool indexed) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        TUShape *s=[TUShape new];
        s->revision=rev;
        s->count=triangles;
        s->n=n;
        if(t->program) {
            s->posed=[t->device newBufferWithLength:n*36ul options:MTLResourceStorageModePrivate];
            if(!s->posed) { t->failed=YES; return NULL; }
        }
        s->offset=indexed ? n*36ul : 0;
        s->vertices=[t->device newBufferWithLength:n*36ul+(indexed ? 6ul*triangles : 0)
            options:MTLResourceStorageModeShared];
        if(!s->vertices) { t->failed=YES; return NULL; }
        t->shapes[shapeKey(t,key)]=s;
        selectShape(t,s);
        return s->vertices.contents;
    }
}

bool tu_metal_texture(void *context,unsigned name,uint64_t revision) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        t->map=nil;
        if(!name) return true;
        TUImage *im=t->textures[@(name)];
        if(!im || im->revision!=revision) return false;
        t->map=im;
        if(im->frame!=t->frame) {
            im->frame=t->frame;
            [t->maps addObject:im];
        }
        return true;
    }
}

void tu_metal_image(void *context,unsigned name,uint64_t rev,int w,int h,const void *rgba) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        TUImage *im=[TUImage new];
        im->revision=rev;
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB
            width:w height:h mipmapped:YES];
        im->needsMips=w>1 || h>1;
        d.storageMode=MTLStorageModeShared;
        im->texture=[t->device newTextureWithDescriptor:d];
        if(!im->texture) { t->failed=YES; return; }
        [im->texture replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:rgba bytesPerRow:w*4];
        t->textures[@(name)]=im;
        tu_metal_texture(context,name,rev);
    }
}

void tu_metal_instance(void *context,const float *matrix,unsigned mask,TUMaterial material,unsigned projection) {
    TUTracer *t=tracer(context);
    TUShape *s=t->shape;
    Placement p={0};
    p.options=MTLAccelerationStructureInstanceOptionOpaque;
    p.mask=mask;
    // Every instance can appear in a mirror. Cutouts, thin refraction
    // and blended shadow casters require the general shader.
    BOOL solid=(mask&128)!=0;
    if(material.surface[3]>0 || (!solid && (material.eta<.99999f ||
       ((mask&2) && material.surface[3]<0)))) t->simple=NO;
    p.accelerationStructureIndex=(uint32_t)s->index;
    Hit h={.vertices=(s->posed ?: s->vertices).gpuAddress,.material=material,
        .projection=projection,.mask=mask,.rest=s->vertices.gpuAddress};
    if(s->offset) h.indices=h.rest+s->offset;
    if(t->map) h.image=t->map->texture.gpuResourceID._impl;
    for(int j=0;j<4;j++) {
        memcpy(&p.transformationMatrix.columns[j],matrix+4*j,12);
        if(j<3) memcpy(h.columns[j],matrix+4*j,12);
    }
    [t->placements appendBytes:&p length:sizeof p];
    [t->hits appendBytes:&h length:sizeof h];
    t->stats.instances++;
    t->stats.triangles+=s->count;
}

static id<MTLBuffer> storage(TUTracer *t,id<MTLBuffer> b,NSUInteger bytes) {
    if(b.length>=bytes) return b;
    return [t->device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
}

// On one ordered queue each build can reuse the preceding build's scratch.
// End the encoder before aliasing scratch or consuming a newly built BLAS.
static id<MTLAccelerationStructure> build(TUTracer *t,id<MTLCommandBuffer> cmd,
        MTLAccelerationStructureDescriptor *d,id<MTLAccelerationStructure> refit) {
    MTLAccelerationStructureSizes sizes=[t->device accelerationStructureSizesWithDescriptor:d];
    NSUInteger bytes=refit ? sizes.refitScratchBufferSize : sizes.buildScratchBufferSize;
    if(!t->scratch || t->scratch.length<bytes)
        t->scratch=[t->device newBufferWithLength:MAX(4096,bytes) options:MTLResourceStorageModePrivate];
    id<MTLAccelerationStructure> tree=refit ?: [t->device newAccelerationStructureWithSize:sizes.accelerationStructureSize];
    if(!tree || !t->scratch) return nil;
    id<MTLAccelerationStructureCommandEncoder> enc=[cmd accelerationStructureCommandEncoder];
    if(refit) [enc refitAccelerationStructure:tree descriptor:d destination:nil scratchBuffer:t->scratch scratchBufferOffset:0];
    else [enc buildAccelerationStructure:tree descriptor:d scratchBuffer:t->scratch scratchBufferOffset:0];
    [enc endEncoding];
    return enc ? tree : nil;
}

#include "metal_field.h"

// Private scratch is shared by ordered submissions. Only the dispatch
// header is CPU-visible and rotates with the completed frame slot.
static unsigned prepareShadows(TUTracer *t,TUFrame *f) {
    NSUInteger pixels=(NSUInteger)f->camera.width*f->camera.height;
    if(!f->stats.specialized || !t->shadowLimit || pixels>2097152) return 0;
    unsigned capacity=MIN(pixels,t->shadowLimit);
    // Match ShadowRay and PathColor in hardware.metal. Only a pixel
    // with at least one accepted ray needs storage, indexed by its head.
    if(t->shadowJobs.length<44*capacity)
        t->shadowJobs=[t->device newBufferWithLength:44*capacity options:MTLResourceStorageModePrivate];
    if(t->partial.length<16*capacity)
        t->partial=[t->device newBufferWithLength:16*capacity options:MTLResourceStorageModePrivate];
    f->shadowDispatch=storage(t,f->shadowDispatch,16);
    if(!t->shadowJobs || !t->partial || !f->shadowDispatch) return 0;
    uint32_t header[4]={1,1,1,0};
    memcpy(f->shadowDispatch.contents,header,sizeof header);
    return capacity;
}

static BOOL encode(TUTracer *t,TUFrame *f,id<MTLCommandBuffer> cmd,BOOL pipeline) {
    id<MTLComputeCommandEncoder> motion=nil;
    for(TUShape *s in t->active) if(s->dirty) {
        if(!motion) motion=[cmd computeCommandEncoder];
        [motion setComputePipelineState:s->program];
        [motion setBuffer:s->vertices offset:0 atIndex:0];
        [motion setBuffer:s->posed offset:0 atIndex:1];
        [motion setBytes:&s->job length:sizeof(TUJob) atIndex:2];
        [motion dispatchThreads:MTLSizeMake(s->n,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
        t->stats.deformed+=s->n;
    }
    [motion endEncoding];
    NSMutableArray *trees=[NSMutableArray arrayWithCapacity:t->active.count];
    NSUInteger refitBytes=0;
    for(TUShape *s in t->active) {
        if(!s->tree) {
            MTLAccelerationStructureTriangleGeometryDescriptor *g=[MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
            g.vertexBuffer=s->posed ?: s->vertices;
            g.vertexStride=36;
            g.vertexFormat=MTLAttributeFormatFloat3;
            g.triangleCount=s->count;
            g.opaque=YES;
            if(s->offset) {
                g.indexBuffer=s->vertices;
                g.indexBufferOffset=s->offset;
                g.indexType=MTLIndexTypeUInt16;
            }
            MTLPrimitiveAccelerationStructureDescriptor *d=[MTLPrimitiveAccelerationStructureDescriptor descriptor];
            d.geometryDescriptors=@[g];
            if(s->posed) {
                d.usage=MTLAccelerationStructureUsageRefit;
                s->geometry=d;
                NSUInteger size=[t->device accelerationStructureSizesWithDescriptor:d].refitScratchBufferSize;
                s->refitBytes=MAX(256,(size+255)&~(NSUInteger)255);
            }
            t->stats.builds++;
            s->tree=build(t,cmd,d,nil);
            if(!s->tree) return NO;
            s->dirty=NO;
        } else if(s->dirty) {
            refitBytes+=s->refitBytes;
            t->stats.refits++;
        }
        [trees addObject:s->tree];
    }
    if(refitBytes) {
        // Independent meshes may refit together with disjoint scratch.
        // Cap additional storage and start a new encoder before reusing
        // any bytes. End the entire batch before updating the scene.
        NSUInteger budget=MIN(refitBytes,8ul*1024*1024);
        if(t->scratch.length<budget) {
            id<MTLBuffer> larger=[t->device newBufferWithLength:budget options:MTLResourceStorageModePrivate];
            if(larger) t->scratch=larger;
        }
        id<MTLAccelerationStructureCommandEncoder> batch=nil;
        NSUInteger offset=0;
        for(TUShape *s in t->active) if(s->dirty) {
            if(offset+s->refitBytes>t->scratch.length) {
                [batch endEncoding];
                batch=nil;
                offset=0;
            }
            if(s->refitBytes>t->scratch.length) {
                if(!build(t,cmd,s->geometry,s->tree)) return NO;
            } else {
                if(!batch) batch=[cmd accelerationStructureCommandEncoder];
                if(!batch) return NO;
                [batch refitAccelerationStructure:s->tree descriptor:s->geometry destination:nil
                    scratchBuffer:t->scratch scratchBufferOffset:offset];
                offset+=s->refitBytes;
            }
            s->dirty=NO;
        }
        [batch endEncoding];
    }
    TUFrame *prev=t->previous;
    BOOL compatible=t->scene && !t->stats.builds && prev->stats.instances==t->stats.instances &&
        prev->stats.meshes==t->active.count;
    Placement *old=prev->placements.contents,*now=t->placements.mutableBytes;
    Hit *oldHits=prev->hits.contents,*newHits=t->hits.mutableBytes;
    for(int i=0;compatible && i<t->stats.instances;i++)
        compatible=oldHits[i].vertices==newHits[i].vertices && old[i].mask==now[i].mask &&
            old[i].accelerationStructureIndex==now[i].accelerationStructureIndex;
    BOOL changed=t->stats.refits || !compatible || (t->placements.length && memcmp(old,now,t->placements.length));
    f->placements=storage(t,f->placements,MAX(sizeof(Placement),t->placements.length));
    f->hits=storage(t,f->hits,MAX(sizeof(Hit),t->hits.length));
    if(!f->placements || !f->hits) return NO;
    if(t->stats.instances) {
        memcpy(f->placements.contents,now,t->placements.length);
        memcpy(f->hits.contents,newHits,t->hits.length);
    }
    if(changed) {
        MTLInstanceAccelerationStructureDescriptor *d=[MTLInstanceAccelerationStructureDescriptor descriptor];
        d.instancedAccelerationStructures=trees;
        d.instanceDescriptorBuffer=f->placements;
        d.instanceCount=t->stats.instances;
        d.usage=MTLAccelerationStructureUsageRefit;
        t->scene=build(t,cmd,d,compatible ? t->scene : nil);
        if(!t->scene) return NO;
        t->stats.updates=compatible ? 1 : 2;
    }
    t->stats.meshes=(int)t->active.count;
    t->stats.maps=(int)t->maps.count;
    f->stats=t->stats;
    TUCamera c=f->camera;
    f->stats.samples=c.samples;
    f->stats.specialized=t->simple && c.samples==1 && !f->stats.interactive;
    // The general control also keeps the camera's usual shadow queue.
    // It isolates changes to light transport from camera ray scheduling.
    BOOL serial=getenv("TUREAL_SERIAL_TRANSPORT")!=NULL;
    f->solidLight=t->simple && !serial;
    unsigned capacity=prepareShadows(t,f);
    f->stats.shadowCapacity=capacity;
    // Compare exact shader inputs. The last frame can still be in flight,
    // but the CPU-written input buffers are immutable until we rotate.
    BOOL same=t->ready && f->solidLight==prev->solidLight && !changed && !t->stats.uploaded && !memcmp(&t->field,&t->priorField,sizeof(TUField)) &&
        !memcmp(prev->camera.sun,c.sun,sizeof c.sun) &&
        (!t->hits.length || !memcmp(oldHits,newHits,t->hits.length)) &&
        !memcmp(prev->lights.contents,f->lights.contents,(NSUInteger)c.sun[3]*sizeof(TULamp));
    if(same && !pipeline && !t->queued && prev->stats.interactive==f->stats.interactive &&
        prev->stats.specialized==f->stats.specialized &&
        prev->stats.shadowCapacity==f->stats.shadowCapacity && !memcmp(&prev->camera,&c,sizeof c)) {
        f->stats.reused=2;
        return YES;
    }
    f->stats.reused=same;
    f->output=outputImage(t->display,t->device,f->output,c.width,c.height);
    if(!f->output || !prepareField(t,f,cmd,same)) return NO;
    id<MTLBlitCommandEncoder> blit=nil;
    for(TUImage *im in t->maps) if(im->needsMips) {
        if(!blit) blit=[cmd blitCommandEncoder];
        [blit generateMipmapsForTexture:im->texture];
        im->needsMips=NO;
    }
    [blit endEncoding];
    BOOL overlap=!serial && !same && f->stats.cells && f->stats.photons;
    id<MTLComputeCommandEncoder> enc=overlap ?
        [cmd computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent] : [cmd computeCommandEncoder];
    [enc setAccelerationStructure:t->scene atBufferIndex:0];
    [enc setBuffer:f->hits offset:0 atIndex:1];
    // The first synchronous frame is also the next queued output. A
    // drawable is single-use, so keep that frame on the shared surface.
    BOOL delayed=pipeline && t->queued && prev->camera.target[3]==c.target[3];
    f->drawable=wantsFilm && delayed && f->output->rectangle ? filmImage(t->device,f->output->color) : nil;
    [enc setTexture:f->drawable ? f->drawable.texture : f->output->color atIndex:4];
    [enc setBytes:&c length:sizeof c atIndex:3];
    [enc setBuffer:f->lights offset:0 atIndex:4];
    for(TUShape *s in t->active) {
        [enc useResource:s->tree usage:MTLResourceUsageRead];
        [enc useResource:s->vertices usage:MTLResourceUsageRead];
        if(s->posed) [enc useResource:s->posed usage:MTLResourceUsageRead];
    }
    for(TUImage *im in t->maps) [enc useResource:im->texture usage:MTLResourceUsageRead];
    transport(t,enc,same,f->solidLight);
    if(capacity) {
        [enc setBuffer:t->shadowJobs offset:0 atIndex:9];
        [enc setBuffer:t->partial offset:0 atIndex:10];
        [enc setBuffer:f->shadowDispatch offset:0 atIndex:11];
    }
    [enc setBytes:&capacity length:sizeof capacity atIndex:12];
    [enc setComputePipelineState:capacity ? t->batched : (f->stats.interactive ? t->interactive :
        (f->stats.specialized ? t->solidReference : t->kernel))];
    MTLSize grid=MTLSizeMake(c.width,c.height,1),tile=MTLSizeMake(8,8,1);
    [enc dispatchThreads:grid threadsPerThreadgroup:tile];
    if(capacity) {
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        // Both passes use the same GPU-produced group count. The resolve
        // work scales with queued rays even on a mostly empty screen.
        MTLSize group=MTLSizeMake(64,1,1);
        [enc setComputePipelineState:t->shadow];
        [enc dispatchThreadgroupsWithIndirectBuffer:f->shadowDispatch indirectBufferOffset:0 threadsPerThreadgroup:group];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        [enc setComputePipelineState:t->resolveShadows];
        [enc dispatchThreadgroupsWithIndirectBuffer:f->shadowDispatch indirectBufferOffset:0 threadsPerThreadgroup:group];
    }
    [enc endEncoding];
    return YES;
}

static BOOL complete(TUFrame *f) {
    [f->submission waitUntilCompleted];
    if(f->submission.error) {
        NSLog(@"Tureal Metal execution: %@",f->submission.error);
        return NO;
    }
    return YES;
}

const void *tu_metal_render(void *context,TUCamera camera,const TULamp *lights,bool pipeline,bool interactive,TUTraceStats *stats) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        TUFrame *f=t->current,*prev=t->previous;
        if(t->failed) return NULL;
        f->camera=camera;
        t->stats.interactive=interactive;
        NSUInteger length=(NSUInteger)camera.sun[3]*sizeof(TULamp);
        f->lights=storage(t,f->lights,MAX(length,sizeof(TULamp)));
        if(!f->lights) return NULL;
        memcpy(f->lights.contents,lights,length);
        f->submission=[t->queue commandBuffer];
        if(!f->submission || !encode(t,f,f->submission,pipeline)) return NULL;
        if(f->stats.reused==2) {
            *stats=prev->stats;
            stats->deformed=stats->builds=stats->refits=stats->updates=stats->uploaded=0;
            stats->gpu_ms=stats->wait_ms=0;
            stats->reused=2;
            f->submission=nil;
            return publish(t->display,prev->output,stats);
        }
        // When an overlay returns, copy the queued drawable to its GL
        // surface ahead of the new trace. Waiting behind that trace here
        // would introduce a second full frame of latency on the switch.
        BOOL delayed=pipeline && t->queued && prev->camera.target[3]==camera.target[3];
        id<MTLCommandBuffer> transfer=nil;
        if(delayed && !wantsFilm && prev->drawable) {
            transfer=[t->queue commandBuffer];
            id<MTLBlitCommandEncoder> blit=[transfer blitCommandEncoder];
            if(!blit) return NULL;
            [blit copyFromTexture:prev->drawable.texture toTexture:prev->output->color];
            [blit endEncoding];
            [transfer commit];
        }
        [f->submission commit];
        t->ready=YES;
        t->priorField=t->field;
        // The command buffer retains resources through completion, even
        // when streaming replaces an entire cut during the following frame.
        if(t->shapes.count>t->active.count)
            for(id k in t->shapes.allKeys) if(t->shapes[k]->frame!=t->frame) [t->shapes removeObjectForKey:k];
        if(t->textures.count>t->maps.count)
            for(NSNumber *k in t->textures.allKeys) if(t->textures[k]->frame!=t->frame) [t->textures removeObjectForKey:k];
        // A scale change only affects the new submission. Draining both
        // here would skip a pose and display its successor twice. Drain
        // on a window aspect change so the old lens is never stretched.
        TUFrame *out=delayed ? prev : f;
        double start=NSProcessInfo.processInfo.systemUptime;
        if(t->queued && !complete(prev)) return NULL;
        if(!delayed && !complete(f)) return NULL;
        if(transfer) {
            [transfer waitUntilCompleted];
            if(transfer.status!=MTLCommandBufferStatusCompleted) return NULL;
            prev->drawable=nil;
        }
        if(!delayed) prev->drawable=nil;
        *stats=out->stats;
        if(stats->shadowCapacity) {
            unsigned requested=((uint32_t *)out->shadowDispatch.contents)[3];
            stats->shadowCount=MIN(requested,(unsigned)stats->shadowCapacity);
            stats->shadowFallback=requested-stats->shadowCount;
        }
        stats->wait_ms=1000*(NSProcessInfo.processInfo.systemUptime-start);
        stats->gpu_ms=1000*(out->submission.GPUEndTime-out->submission.GPUStartTime);
        t->queued=pipeline;
        t->current=prev;
        t->previous=f;
        if(wantsFilm && out->drawable) {
            prepared=out->drawable;
            out->drawable=nil;
            stats->shared=1;
            stats->width=(int)out->output->color.width;
            stats->height=(int)out->output->color.height;
            return (__bridge const void *)out->output;
        }
        return publish(t->display,out->output,stats);
    }
}
