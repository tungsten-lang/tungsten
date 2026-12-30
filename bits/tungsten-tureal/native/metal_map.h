// The same TUDisplay bridge handles older drivers and hidden captures.
// The usual live path resolves MSAA straight into the CAMetalLayer.
typedef struct { float xyz[3],norm[3]; uint8_t rgba[4]; } TUMapVertex;
_Static_assert(sizeof(TUMapVertex)==28 && sizeof(TUMapInk)==24 && sizeof(TUMapPose)==32,"map shader layout");

@interface TUMapRenderer : NSObject {
@public
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLRenderPipelineState> shadowPSO,colorPSO,inkPSO;
    id<MTLDepthStencilState> depthTest,overlay;
    id<MTLTexture> sun,color,depth,fonts[4];
    id<MTLBuffer> glyphs;
    NSMutableDictionary<NSNumber *,id<MTLBuffer>> *meshes;
    NSMutableData *casters;
    TUDisplay *display;
    TUOutput *output;
    NSUInteger samples;
    int uploads;
    BOOL dirty;
}
@end
@implementation TUMapRenderer
@end

static id<MTLTexture> mapTarget(TUMapRenderer *m,MTLPixelFormat fmt,NSUInteger w,NSUInteger h,bool sampled) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
    d.storageMode=MTLStorageModePrivate;
    d.usage=MTLTextureUsageRenderTarget;
    if(sampled) d.usage|=MTLTextureUsageShaderRead;
    else if(m->samples>1) {
        d.textureType=MTLTextureType2DMultisample;
        d.sampleCount=m->samples;
    }
    return [m->device newTextureWithDescriptor:d];
}

static id<MTLRenderPipelineState> mapPipeline(TUMapRenderer *m,id<MTLLibrary> lib,NSString *vs,NSString *fs,BOOL blend) {
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:vs];
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    if(fs) {
        p.fragmentFunction=[lib newFunctionWithName:fs];
        p.rasterSampleCount=m->samples;
        MTLRenderPipelineColorAttachmentDescriptor *a=p.colorAttachments[0];
        a.pixelFormat=MTLPixelFormatBGRA8Unorm;
        if(blend) {
            a.blendingEnabled=YES;
            a.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
            a.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
            a.sourceAlphaBlendFactor=MTLBlendFactorOne;
            a.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
        }
    }
    if(!p.vertexFunction || (fs && !p.fragmentFunction)) return nil;
    NSError *err=nil;
    id<MTLRenderPipelineState> result=[m->device newRenderPipelineStateWithDescriptor:p error:&err];
    if(!result) NSLog(@"Map pipeline %@ failed: %@",vs,err);
    return result;
}

bool tu_map_available(void) {
    @autoreleasepool { return MTLCreateSystemDefaultDevice()!=nil; }
}

void *tu_map_new(const char *source) {
    @autoreleasepool {
        TUMapRenderer *m=[TUMapRenderer new];
        m->device=MTLCreateSystemDefaultDevice();
        if(!m->device) return NULL;
        m->queue=[m->device newCommandQueue];
        m->display=[TUDisplay new];
        m->display->raster=YES;
        m->meshes=[NSMutableDictionary dictionary];
        m->casters=[NSMutableData data];
        m->samples=[m->device supportsTextureSampleCount:4] ? 4 : 1;
        m->sun=mapTarget(m,MTLPixelFormatDepth32Float,2048,2048,true);
        m->dirty=YES;
        MTLDepthStencilDescriptor *depth=[MTLDepthStencilDescriptor new];
        m->overlay=[m->device newDepthStencilStateWithDescriptor:depth];
        depth.depthWriteEnabled=YES;
        depth.depthCompareFunction=MTLCompareFunctionLess;
        m->depthTest=[m->device newDepthStencilStateWithDescriptor:depth];
        NSError *err=nil;
        id<MTLLibrary> lib=[m->device newLibraryWithSource:[NSString stringWithUTF8String:source] options:nil error:&err];
        if(!lib) { NSLog(@"Map shader failed: %@",err); return NULL; }
        m->shadowPSO=mapPipeline(m,lib,@"mapDepth",nil,NO);
        m->colorPSO=mapPipeline(m,lib,@"mapVertex",@"mapColor",NO);
        m->inkPSO=mapPipeline(m,lib,@"inkVertex",@"inkColor",YES);
        if(!m->queue || !m->shadowPSO || !m->colorPSO || !m->inkPSO || !m->sun || !m->depthTest || !m->overlay)
            return NULL;
        return (__bridge_retained void *)m;
    }
}
void tu_map_close(void *ptr) { if(ptr) CFBridgingRelease(ptr); }

bool tu_map_font(void *ptr,int slot,int w,int h,const uint8_t *data) {
    @autoreleasepool {
        TUMapRenderer *m=(__bridge TUMapRenderer *)ptr;
        if(!data || slot<0 || slot>=4 || w<=0 || h<=0) return false;
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:w height:h mipmapped:NO];
        d.storageMode=MTLStorageModeShared;
        d.usage=MTLTextureUsageShaderRead;
        m->fonts[slot]=[m->device newTextureWithDescriptor:d];
        [m->fonts[slot] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:data bytesPerRow:w];
        return m->fonts[slot]!=nil;
    }
}

bool tu_map_upload(void *ptr,int slot,int count,const float *xyz,const float *normal,const uint8_t *color) {
    @autoreleasepool {
        TUMapRenderer *m=(__bridge TUMapRenderer *)ptr;
        m->dirty=YES;
        if(!count) { [m->meshes removeObjectForKey:@(slot)]; return true; }
        id<MTLBuffer> buffer=[m->device newBufferWithLength:count*sizeof(TUMapVertex) options:MTLResourceStorageModeShared];
        if(!buffer) return false;
        TUMapVertex *p=buffer.contents;
        for(int i=0;i<count;i++) {
            memcpy(p[i].xyz,xyz+3*i,12);
            memcpy(p[i].norm,normal+3*i,12);
            memcpy(p[i].rgba,color+4*i,4);
        }
        m->meshes[@(slot)]=buffer;
        m->uploads++;
        return true;
    }
}

static void mapTriangles(TUMapRenderer *m,id<MTLRenderCommandEncoder> enc,TUMapFrame *f,
                         const TUMapPose *poses,int count,TUMapStats *stats) {
    [enc setVertexBytes:f length:sizeof *f atIndex:1];
    [enc setDepthStencilState:m->depthTest];
    [enc setFrontFacingWinding:MTLWindingCounterClockwise];
    [enc setCullMode:MTLCullModeBack];
    for(int i=0;i<count;i++) {
        if(!stats && !poses[i].casts) continue;
        id<MTLBuffer> buffer=m->meshes[@(poses[i].slot)];
        if(!buffer) continue;
        NSUInteger n=buffer.length/sizeof(TUMapVertex);
        [enc setVertexBuffer:buffer offset:0 atIndex:0];
        [enc setVertexBytes:&poses[i] length:sizeof(TUMapPose) atIndex:2];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:n];
        if(stats) stats->triangles+=(int)n/3;
    }
}

const void *tu_map_draw(void *ptr,TUMapFrame frame,const TUMapPose *poses,int count,
                        const TUMapInk *ink,int vertices,bool window,TUMapStats *stats) {
    @autoreleasepool {
        TUMapRenderer *m=(__bridge TUMapRenderer *)ptr;
        int w=frame.extent[0],h=frame.extent[1];
        if(w<1 || h<1 || w>16384 || h>16384) return NULL;
        m->output=outputImage(m->display,m->device,m->output,w,h);
        if(!m->output) return NULL;
        if(m->depth.width!=w || m->depth.height!=h) {
            m->depth=mapTarget(m,MTLPixelFormatDepth32Float,w,h,false);
            if(m->samples>1) m->color=mapTarget(m,MTLPixelFormatBGRA8Unorm,w,h,false);
        }
        if(!m->depth || (m->samples>1 && !m->color)) return NULL;
        // Exclude non-casting vehicles and the camera from the shadow key.
        NSMutableData *key=[NSMutableData dataWithBytes:frame.light length:sizeof frame.light];
        for(int i=0;i<count;i++) if(poses[i].casts) [key appendBytes:poses+i length:sizeof *poses];
        stats->cached=!m->dirty && [m->casters isEqualToData:key];
        id<MTLCommandBuffer> cmd=[m->queue commandBuffer];
        if(!stats->cached) {
            MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
            pass.depthAttachment.texture=m->sun;
            pass.depthAttachment.clearDepth=1;
            pass.depthAttachment.loadAction=MTLLoadActionClear;
            pass.depthAttachment.storeAction=MTLStoreActionStore;
            id<MTLRenderCommandEncoder> enc=[cmd renderCommandEncoderWithDescriptor:pass];
            if(!enc) return NULL;
            [enc setRenderPipelineState:m->shadowPSO];
            mapTriangles(m,enc,&frame,poses,count,NULL);
            [enc endEncoding];
        }
        NSUInteger bytes=vertices*sizeof(TUMapInk);
        if(bytes>m->glyphs.length) m->glyphs=[m->device newBufferWithLength:bytes+65536 options:MTLResourceStorageModeShared];
        if(bytes && !m->glyphs) return NULL;
        if(bytes) memcpy(m->glyphs.contents,ink,bytes);
        id<CAMetalDrawable> drawable=window && !getenv("TUREAL_GL_PRESENT") ? filmImage(m->device,m->output->color) : nil;
        id<MTLTexture> target=drawable ? drawable.texture : m->output->color;
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
        pass.depthAttachment.texture=m->depth;
        pass.depthAttachment.clearDepth=1;
        pass.depthAttachment.loadAction=MTLLoadActionClear;
        pass.depthAttachment.storeAction=MTLStoreActionDontCare;
        MTLRenderPassColorAttachmentDescriptor *a=pass.colorAttachments[0];
        a.loadAction=MTLLoadActionClear;
        a.clearColor=MTLClearColorMake(.08,.18,.19,1);
        a.texture=m->samples>1 ? m->color : target;
        a.storeAction=m->samples>1 ? MTLStoreActionMultisampleResolve : MTLStoreActionStore;
        if(m->samples>1) a.resolveTexture=target;
        id<MTLRenderCommandEncoder> enc=[cmd renderCommandEncoderWithDescriptor:pass];
        if(!enc) return NULL;
        [enc setRenderPipelineState:m->colorPSO];
        [enc setFragmentTexture:m->sun atIndex:0];
        [enc setFragmentBytes:&frame length:sizeof frame atIndex:1];
        [enc setScissorRect:(MTLScissorRect){0,0,(NSUInteger)frame.extent[2],h}];
        mapTriangles(m,enc,&frame,poses,count,stats);
        if(vertices) {
            [enc setScissorRect:(MTLScissorRect){0,0,w,h}];
            [enc setCullMode:MTLCullModeNone];
            [enc setDepthStencilState:m->overlay];
            [enc setRenderPipelineState:m->inkPSO];
            [enc setVertexBuffer:m->glyphs offset:0 atIndex:0];
            for(int i=0;i<4;i++) [enc setFragmentTexture:m->fonts[i] atIndex:i];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:vertices];
        }
        [enc endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        if(cmd.status!=MTLCommandBufferStatusCompleted) { NSLog(@"Map command failed: %@",cmd.error); return NULL; }
        m->dirty=NO;
        m->casters=key;
        stats->ms=(cmd.GPUEndTime-cmd.GPUStartTime)*1000;
        stats->samples=(int)m->samples;
        stats->uploads=m->uploads;
        m->uploads=0;
        if(drawable) { prepared=drawable; stats->direct=true; return ptr; }
        TUTraceStats result={0};
        const void *pixels=publish(m->display,m->output,&result);
        return result.shared ? ptr : pixels;
    }
}
