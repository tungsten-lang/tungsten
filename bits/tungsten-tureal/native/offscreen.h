// macOS hidden captures use a drawable-free OpenGL context. A sleeping
// display can leave GLFW with no primary monitor, even for hidden windows.
#ifdef __APPLE__
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <dlfcn.h>
#include <time.h>

static CGLContextObj context;
static RenderTexture2D canvas;
static double epoch;

static double monotonic(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec*1e-9;
}

static void *load_gl(const char *name) { return dlsym(RTLD_DEFAULT,name); }

static void close_canvas(void) {
    glDeleteRenderbuffers(1,&canvas.texture.id);
    glDeleteRenderbuffers(1,&canvas.depth.id);
    glDeleteFramebuffers(1,&canvas.id);
    canvas=(RenderTexture2D){0};
    rlglClose();
    CGLSetCurrentContext(NULL);
    CGLReleaseContext(context);
    context=NULL;
}

static void attachment(GLuint *buffer, GLenum type, GLenum format, int w, int h) {
    glGenRenderbuffers(1,buffer);
    glBindRenderbuffer(GL_RENDERBUFFER,*buffer);
    glRenderbufferStorageMultisample(GL_RENDERBUFFER,4,format,w,h);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER,type,GL_RENDERBUFFER,*buffer);
}

static bool open_canvas(int w, int h) {
    CGLPixelFormatAttribute attrs[]={
        kCGLPFAOpenGLProfile,(CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core,
        kCGLPFAAccelerated,kCGLPFAAllowOfflineRenderers,0
    };
    CGLPixelFormatObj fmt=NULL;
    GLint count=0;
    if(CGLChoosePixelFormat(attrs,&fmt,&count)!=kCGLNoError || !fmt) return false;
    CGLError result=CGLCreateContext(fmt,NULL,&context);
    CGLReleasePixelFormat(fmt);
    if(result!=kCGLNoError) return false;
    if(CGLSetCurrentContext(context)!=kCGLNoError) {
        CGLReleaseContext(context);
        context=NULL;
        return false;
    }
    rlLoadExtensions(load_gl);
    rlglInit(w,h);
    glGenFramebuffers(1,&canvas.id);
    glBindFramebuffer(GL_FRAMEBUFFER,canvas.id);
    canvas.texture.width=w;
    canvas.texture.height=h;
    attachment(&canvas.texture.id,GL_COLOR_ATTACHMENT0,GL_RGBA8,w,h);
    attachment(&canvas.depth.id,GL_DEPTH_ATTACHMENT,GL_DEPTH_COMPONENT24,w,h);
    bool ok=glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
    glBindFramebuffer(GL_FRAMEBUFFER,0);
    glBindRenderbuffer(GL_RENDERBUFFER,0);
    if(!ok) close_canvas();
    epoch=monotonic();
    return ok;
}

static Image read_canvas(void) {
    int w=canvas.texture.width, h=canvas.texture.height;
    RenderTexture2D target=LoadRenderTexture(w,h);
    glBindFramebuffer(GL_READ_FRAMEBUFFER,canvas.id);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,target.id);
    glBlitFramebuffer(0,0,w,h,0,0,w,h,GL_COLOR_BUFFER_BIT,GL_NEAREST);
    glBindFramebuffer(GL_FRAMEBUFFER,target.id);
    Image image={rlReadScreenPixels(w,h),w,h,1,PIXELFORMAT_UNCOMPRESSED_R8G8B8A8};
    UnloadRenderTexture(target);
    glBindFramebuffer(GL_FRAMEBUFFER,canvas.id);
    return image;
}
#endif
