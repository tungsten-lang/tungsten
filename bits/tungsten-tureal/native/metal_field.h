// Private textures are shared by successive submissions on the same
// ordered queue. Per-frame constants are copied by setBytes.
static id<MTLTexture> fieldImage(TUTracer *t,NSUInteger side,NSUInteger layers) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor new];
    d.textureType=layers ? MTLTextureType2DArray : MTLTextureType3D;
    d.width=d.height=side;
    d.depth=layers ? 1 : side;
    d.arrayLength=layers ?: 1;
    d.pixelFormat=MTLPixelFormatRGBA16Float;
    d.storageMode=MTLStorageModePrivate;
    d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    return [t->device newTextureWithDescriptor:d];
}

// Replace the texture on revision changes. A previous submission may
// still be sampling the old data on the ordered Metal command queue.
bool tu_metal_density(void *context,const float *values,int side,uint64_t revision) {
    @autoreleasepool {
        TUTracer *t=tracer(context);
        if(t->density && t->densityRevision==revision && t->density.width==side) return true;
        MTLTextureDescriptor *d=[MTLTextureDescriptor new];
        d.textureType=MTLTextureType3D;
        d.width=d.height=d.depth=side;
        d.pixelFormat=MTLPixelFormatR16Float;
        d.storageMode=MTLStorageModeShared;
        d.usage=MTLTextureUsageShaderRead;
        id<MTLTexture> density=[t->device newTextureWithDescriptor:d];
        int n=side*side*side;
        __fp16 *data=malloc(n*sizeof(*data));
        if(!density || !data) { free(data); return false; }
        for(int i=0;i<n;i++) data[i]=values[i];
        [density replaceRegion:MTLRegionMake3D(0,0,0,side,side,side) mipmapLevel:0 slice:0
            withBytes:data bytesPerRow:2*side bytesPerImage:2*side*side];
        free(data);
        t->density=density;
        t->densityRevision=revision;
        t->stats.uploaded=n;
        return true;
    }
}

static BOOL prepareField(TUTracer *t,TUFrame *f,id<MTLCommandBuffer> cmd,BOOL same) {
    TUField *v=&t->field;
    if(!t->density) {
        float one=1;
        if(!tu_metal_density((__bridge void *)t,&one,1,0)) return NO;
    }
    NSUInteger n=MAX(v->side,1u);
    f->stats.cells=v->side*v->side*v->side;
    if(t->air[0].width!=n) {
        for(int i=0;i<3;i++) t->air[i]=fieldImage(t,n,0);
        t->links=[t->device newBufferWithLength:12*n*n*n options:MTLResourceStorageModePrivate];
    }
    NSUInteger w=1,beams=(v->refract&2) ? v->beams : 0,layers=MAX(1ul,beams);
    for(int i=0;i<beams;i++) {
        NSUInteger side=(NSUInteger)v->beam[i].focus[3];
        w=MAX(w,side);
        f->stats.photons+=side*side;
    }
    if(t->caustic.width!=w || t->caustic.arrayLength!=layers) {
        t->caustic=fieldImage(t,w,layers);
        t->flux=[t->device newBufferWithLength:12*w*w*layers options:MTLResourceStorageModePrivate];
    }
    if(!t->air[0] || !t->air[1] || !t->air[2] || !t->links || !t->caustic || !t->flux) return NO;
    if(!same && (v->refract&2) && v->beams) {
        id<MTLBlitCommandEncoder> b=[cmd blitCommandEncoder];
        [b fillBuffer:t->flux range:NSMakeRange(0,t->flux.length) value:0];
        [b endEncoding];
    }
    return YES;
}

// Inject light into the volume while tracing the projectors. Neither
// reads the other output. Resolve the photon atlas alongside the first
// scatter order, then make both available to the camera.
static void transport(TUTracer *t,id<MTLComputeCommandEncoder> enc,BOOL same,BOOL solid) {
    TUField *v=&t->field;
    [enc setBytes:v length:sizeof(TUField) atIndex:5];
    [enc setTexture:t->density atIndex:5];
    NSUInteger n=v->side;
    int src=same && v->orders>1 ? 1+(v->orders-2)%2 : 0;
    BOOL focusing=!same && (v->refract&2) && v->beams;
    MTLSize plane=MTLSizeMake(t->caustic.width,t->caustic.width,v->beams),tile=MTLSizeMake(4,8,1);
    MTLSize grid=MTLSizeMake(n,n,n),group=MTLSizeMake(4,4,4);
    if(focusing) {
        [enc setComputePipelineState:solid ? t->solidPhotons : t->photons];
        [enc setBuffer:t->flux offset:0 atIndex:7];
        uint32_t pitch=(uint32_t)t->caustic.width;
        [enc setBytes:&pitch length:4 atIndex:8];
        [enc dispatchThreads:plane threadsPerThreadgroup:tile];
    }
    if(n && !same) {
        [enc setComputePipelineState:solid ? t->solidInject : t->inject];
        [enc setTexture:t->air[0] atIndex:0];
        [enc setBuffer:t->links offset:0 atIndex:6];
        [enc dispatchThreads:grid threadsPerThreadgroup:group];
    }
    if((n && !same) || focusing)
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers|MTLBarrierScopeTextures];
    if(focusing) {
        [enc setComputePipelineState:t->resolve];
        [enc setTexture:t->caustic atIndex:3];
        [enc dispatchThreads:plane threadsPerThreadgroup:tile];
    }
    if(n && !same && v->orders>1) {
        for(int order=1;order<v->orders;order++) {
            int dst=1+(order-1)%2;
            [enc setComputePipelineState:t->scatter];
            [enc setTexture:t->air[src] atIndex:1];
            [enc setTexture:t->air[dst] atIndex:2];
            [enc dispatchThreads:grid threadsPerThreadgroup:group];
            [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
            src=dst;
        }
    } else if(focusing) {
        // Without a scattering pass there is no later texture barrier.
        [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
    }
    [enc setTexture:t->air[src] atIndex:0];
    [enc setTexture:t->caustic atIndex:3];
}
