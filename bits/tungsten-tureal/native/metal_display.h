// Share a completed Metal color image with the raylib GL context. All
// methods run on its owner thread. A GL fence protects the last sampler
// read and Metal completion protects the next one in the other direction.
#define GL_SILENCE_DEPRECATION
#import <IOSurface/IOSurface.h>
#import <pthread/qos.h>
#import <pthread.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <OpenGL/CGLIOSurface.h>

// Keep timing-sensitive work on the window thread while a live Metal
// view is active. End the activity on pause, renderer change or close.
void tu_metal_pacing(bool active) {
    static id token;
    static qos_class_t previous;
    static int priority;
    static BOOL changed;
    if(active==(token!=nil)) return;
    @autoreleasepool {
        if(active) {
            changed=pthread_get_qos_class_np(pthread_self(),&previous,&priority)==0 &&
                previous!=QOS_CLASS_UNSPECIFIED && previous!=QOS_CLASS_USER_INTERACTIVE &&
                !pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);
            token=[[NSProcessInfo processInfo] beginActivityWithOptions:
                NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical
                reason:@"Presenting a live Tureal Metal scene"];
        } else {
            [[NSProcessInfo processInfo] endActivity:token];
            if(changed) pthread_set_qos_class_self_np(previous,priority);
            token=nil;
        }
    }
}

@interface TUOutput : NSObject {
@public
    id<MTLTexture> color;
    GLuint rectangle;
    GLsync read;
    NSMutableData *copy;
}
@end
@implementation TUOutput
- (void)dealloc {
    if(read) glDeleteSync(read);
    if(rectangle) glDeleteTextures(1,&rectangle);
}
@end

@interface TUDisplay : NSObject {
@public
    GLuint program,vao;
    TUOutput *spare;
    BOOL raster;
}
@end
@implementation TUDisplay
- (instancetype)init {
    self=[super init];
    if(!self || getenv("TUREAL_COPY_TRACE")) return self;
    const char *source[]={
        "#version 150\nout vec2 uv; void main(){"
        "vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);"
        "uv=vec2(p.x,1.-p.y); gl_Position=vec4(p*2.-1.,0.,1.);}",
        "#version 150\nin vec2 uv; uniform sampler2DRect frame; out vec4 frag;"
        "void main(){frag=texture(frame,uv*vec2(textureSize(frame)));}"
    };
    program=glCreateProgram();
    for(int i=0;i<2;i++) {
        GLuint stage=glCreateShader(i ? GL_FRAGMENT_SHADER : GL_VERTEX_SHADER);
        glShaderSource(stage,1,&source[i],NULL);
        glCompileShader(stage);
        glAttachShader(program,stage);
        glDeleteShader(stage);
    }
    glLinkProgram(program);
    GLint linked=0;
    glGetProgramiv(program,GL_LINK_STATUS,&linked);
    if(linked) glGenVertexArrays(1,&vao);
    else { glDeleteProgram(program); program=0; }
    return self;
}
- (void)dealloc {
    if(vao) glDeleteVertexArrays(1,&vao);
    if(program) glDeleteProgram(program);
}
@end

static TUOutput *outputImage(TUDisplay *display,id<MTLDevice> device,TUOutput *out,uint32_t w,uint32_t h) {
    // Two submissions plus at most one outstanding GL display. Don't
    // wait for the window when a third surface is available.
    if(out && out->read && glClientWaitSync(out->read,0,0)==GL_TIMEOUT_EXPIRED) {
        TUOutput *old=out;
        out=display->spare;
        display->spare=old;
    }
    if(out && out->color.width==w && out->color.height==h) {
        if(out->read) {
            GLenum state=glClientWaitSync(out->read,GL_SYNC_FLUSH_COMMANDS_BIT,GL_TIMEOUT_IGNORED);
            glDeleteSync(out->read);
            out->read=NULL;
            if(state==GL_WAIT_FAILED) glFinish();
        }
        return out;
    }
    out=[TUOutput new];
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:w height:h mipmapped:NO];
    d.storageMode=MTLStorageModeShared;
    d.usage=MTLTextureUsageShaderWrite;
    if(display->raster) d.usage|=MTLTextureUsageRenderTarget;
    if(display->program) {
        NSDictionary *properties=@{(id)kIOSurfaceWidth:@(w),(id)kIOSurfaceHeight:@(h),
            (id)kIOSurfaceBytesPerElement:@4,(id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')};
        IOSurfaceRef surface=IOSurfaceCreate((__bridge CFDictionaryRef)properties);
        if(surface) {
            out->color=[device newTextureWithDescriptor:d iosurface:surface plane:0];
            if(out->color) {
                GLint prev;
                glGetIntegerv(GL_TEXTURE_BINDING_RECTANGLE,&prev);
                glGenTextures(1,&out->rectangle);
                glBindTexture(GL_TEXTURE_RECTANGLE,out->rectangle);
                glTexParameteri(GL_TEXTURE_RECTANGLE,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
                glTexParameteri(GL_TEXTURE_RECTANGLE,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
                glTexParameteri(GL_TEXTURE_RECTANGLE,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
                glTexParameteri(GL_TEXTURE_RECTANGLE,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
                CGLError err=CGLTexImageIOSurface2D(CGLGetCurrentContext(),GL_TEXTURE_RECTANGLE,
                    GL_RGBA8,w,h,GL_BGRA,GL_UNSIGNED_INT_8_8_8_8_REV,surface,0);
                glBindTexture(GL_TEXTURE_RECTANGLE,prev);
                if(err) {
                    glDeleteTextures(1,&out->rectangle);
                    out->rectangle=0;
                }
            }
            CFRelease(surface);
            if(out->rectangle) return out;
        }
    }
    if(!display->raster) d.pixelFormat=MTLPixelFormatRGBA8Unorm;
    out->color=[device newTextureWithDescriptor:d];
    out->copy=[NSMutableData dataWithLength:w*h*4ul];
    return out->color && out->copy ? out : nil;
}

static const void *publish(TUDisplay *display,TUOutput *out,TUTraceStats *stats) {
    stats->shared=out->rectangle!=0;
    stats->width=(int)out->color.width;
    stats->height=(int)out->color.height;
    if(!stats->shared) {
        NSUInteger w=out->color.width,h=out->color.height;
        if(stats->reused!=2)
            [out->color getBytes:out->copy.mutableBytes bytesPerRow:w*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
        if(display->raster && stats->reused!=2) {
            uint8_t *p=out->copy.mutableBytes;
            for(NSUInteger i=0;i<w*h;i++,p+=4) { uint8_t r=p[2]; p[2]=p[0]; p[0]=r; }
        }
        return out->copy.bytes;
    }
    GLint prev,vao,unit,texture;
    glGetIntegerv(GL_CURRENT_PROGRAM,&prev);
    glGetIntegerv(GL_VERTEX_ARRAY_BINDING,&vao);
    glGetIntegerv(GL_ACTIVE_TEXTURE,&unit);
    glActiveTexture(GL_TEXTURE0);
    glGetIntegerv(GL_TEXTURE_BINDING_RECTANGLE,&texture);
    glBindTexture(GL_TEXTURE_RECTANGLE,out->rectangle);
    glUseProgram(display->program);
    glBindVertexArray(display->vao);
    glDrawArrays(GL_TRIANGLES,0,3);
    if(out->read) glDeleteSync(out->read);
    out->read=glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE,0);
    if(!out->read) glFinish();
    glBindVertexArray(vao);
    glUseProgram(prev);
    glBindTexture(GL_TEXTURE_RECTANGLE,texture);
    glActiveTexture(unit);
    // The caller checks shared before interpreting the return pointer.
    return (__bridge const void *)out;
}

// The raylib view remains the input target. A Metal subview presents
// completed, full-resolution frames that have no GL overlays. Keep the
// ordinary IOSurface for changes of renderer, size or overlay state.
#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalLayer.h>

@interface TUFilmView : NSView
@end
@implementation TUFilmView
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static TUFilmView *filmView;
static CAMetalLayer *filmLayer;
static id<CAMetalDrawable> prepared;
static bool wantsFilm,filmFailed;

void tu_metal_film(bool enable) { wantsFilm=enable && !filmFailed && !getenv("TUREAL_GL_PRESENT"); }
bool tu_metal_pending(void) { return prepared!=nil; }

static id<CAMetalDrawable> filmImage(id<MTLDevice> device,id<MTLTexture> source) {
    // This is the Cocoa view already owned by the raylib GL window.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSView *parent=[NSOpenGLContext currentContext].view;
#pragma clang diagnostic pop
    if(!parent || !parent.window || parent.bounds.size.width<=0 || parent.bounds.size.height<=0) return nil;
    if(!filmView) {
        filmView=[[TUFilmView alloc] initWithFrame:parent.bounds];
        filmView.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        filmView.hidden=YES;
        filmLayer=[CAMetalLayer layer];
        filmLayer.device=device;
        filmLayer.pixelFormat=MTLPixelFormatBGRA8Unorm;
        filmLayer.framebufferOnly=NO;
        filmLayer.opaque=YES;
        filmLayer.presentsWithTransaction=NO;
        filmView.layer=filmLayer;
        filmView.wantsLayer=YES;
        [parent addSubview:filmView];
    }
    if(filmView.superview!=parent || filmLayer.device!=device) return nil;
    CGSize size=CGSizeMake(source.width,source.height);
    if(!CGSizeEqualToSize(filmLayer.drawableSize,size)) filmLayer.drawableSize=size;
    id<CAMetalDrawable> drawable=[filmLayer nextDrawable];
    if(!drawable) { filmFailed=true; return nil; }
    if(source.width!=drawable.texture.width || source.height!=drawable.texture.height) return nil;
    if(!(drawable.texture.usage&MTLTextureUsageShaderWrite)) { filmFailed=true; return nil; }
    return drawable;
}

// Explicit captures happen between rendering and presentation. The
// drawable is private GPU storage. Read it only on a capture request.
bool tu_metal_read_film(uint8_t *rgba,int width,int height) {
    @autoreleasepool {
        id<MTLTexture> image=prepared.texture;
        if(!image || !rgba || image.width!=(NSUInteger)width || image.height!=(NSUInteger)height) return false;
        NSUInteger pitch=(image.width*4+255)&~(NSUInteger)255;
        id<MTLBuffer> pixels=[image.device newBufferWithLength:pitch*image.height options:MTLResourceStorageModeShared];
        id<MTLCommandQueue> queue=[image.device newCommandQueue];
        id<MTLCommandBuffer> transfer=[queue commandBuffer];
        id<MTLBlitCommandEncoder> copy=[transfer blitCommandEncoder];
        if(!pixels || !copy) return false;
        [copy copyFromTexture:image sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
            sourceSize:MTLSizeMake(width,height,1) toBuffer:pixels destinationOffset:0
            destinationBytesPerRow:pitch destinationBytesPerImage:pitch*height];
        [copy endEncoding];
        [transfer commit];
        [transfer waitUntilCompleted];
        if(transfer.status!=MTLCommandBufferStatusCompleted) return false;
        for(int y=0;y<height;y++) {
            const uint8_t *row=(const uint8_t *)pixels.contents+y*pitch;
            for(int x=0;x<width;x++,row+=4,rgba+=4) {
                rgba[0]=row[2]; rgba[1]=row[1]; rgba[2]=row[0]; rgba[3]=row[3];
            }
        }
        return true;
    }
}

void tu_metal_present(void) {
    @autoreleasepool {
        if(prepared) {
            [prepared present];
            if(filmView.hidden) filmView.hidden=NO;
        } else if(filmView && !filmView.hidden) filmView.hidden=YES;
        prepared=nil;
        wantsFilm=false;
    }
}

void tu_metal_hide(void) {
    @autoreleasepool {
        prepared=nil;
        [filmView removeFromSuperview];
        filmView=nil;
        filmLayer=nil;
        wantsFilm=filmFailed=false;
    }
}
