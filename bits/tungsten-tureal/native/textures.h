// Synchronous copies only. The codec and GPU never keep a Tungsten pointer.
#ifndef __APPLE__
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include <GL/glext.h>
#endif
extern bool tu_transcode(const unsigned char *,unsigned,unsigned,unsigned,int,unsigned,unsigned char **,const unsigned *);
extern bool tu_bc7(const unsigned char *,unsigned char *,unsigned,unsigned);
extern bool tu_inflate(const unsigned char *,unsigned,unsigned char *,unsigned);
extern bool tu_uastc_planes(const unsigned char *,unsigned char *,unsigned,int);

static unsigned char *tex_bytes(V value,unsigned *size) {
    if(!w_is_bytes(value)) return NULL;
    WArray *a=w_as_array(value);
    if(a->size<1 || a->size>INT32_MAX) return NULL;
    *size=(unsigned)a->size;
    return (unsigned char *)a->slots+a->start;
}

enum { MAX_MIPS=15 };
typedef struct {
    unsigned count, size[MAX_MIPS];
    unsigned char *bytes[MAX_MIPS];
} MipChain;

static bool read_chain(MipChain *out,V array,int w,int h) {
    if(w<=0 || h<=0 || w>16384 || h>16384 || !w_is_array(array)) return false;
    int64_t n=w_as_array(array)->size;
    if(n<1 || n>MAX_MIPS || (1<<(n-1))>(w>h ? w : h)) return false;
    out->count=n;
    for(int i=0;i<n;i++) {
        out->bytes[i]=tex_bytes(w_array_get(array,w_int(i)),out->size+i);
        if(!out->bytes[i]) return false;
    }
    return true;
}

V w_tu_transcode(V source,V width,V height,V format,V levels) {
    int w=I(width), h=I(height), fmt=I(format);
    MipChain m;
    unsigned n;
    unsigned char *src=tex_bytes(source,&n);
    if(!src || (fmt!=0 && fmt!=3 && fmt!=7) || !read_chain(&m,levels,w,h)) return W_FALSE;
    return YES(tu_transcode(src,n,w,h,fmt,m.count,m.bytes,m.size));
}
V w_tu_planes(V source,V target,V channel) {
    unsigned n,bytes;
    int c=I(channel);
    unsigned char *src=tex_bytes(source,&n),*dst=tex_bytes(target,&bytes);
    if(!src || !dst || c < -1 || c>3 || n%16 || bytes!=(c<0 ? n : n/2)) return W_FALSE;
    return YES(tu_uastc_planes(src,dst,n/16,c));
}
V w_tu_bc7(V source,V decoded,V width,V height) {
    int w=I(width),h=I(height);
    unsigned n,bytes;
    unsigned char *src=tex_bytes(source,&n),*dst=tex_bytes(decoded,&bytes);
    if(!src || !dst || w<1 || h<1 || w>16384 || h>16384 ||
        n!=((w+3)/4)*((h+3)/4)*16u || bytes!=w*h*4u) return W_FALSE;
    return YES(tu_bc7(src,dst,w,h));
}
V w_tu_inflate(V source,V decoded) {
    unsigned n,bytes;
    unsigned char *src=tex_bytes(source,&n),*dst=tex_bytes(decoded,&bytes);
    return YES(src && dst && tu_inflate(src,n,dst,bytes));
}

// Use linear internal formats. The stock shaders apply sRGB conversion to
// color and emission only. Signed and HDR blocks require separate formats.
static const GLenum tu_formats[]={GL_RGBA8,0x83F1,0x83F2,0x83F3,0x8DBB,0x8DBD,0,0x8E8C,0x83F0,GL_R8};
enum { TU_BLOCK_FORMAT = 1024 };

V w_tu_compression(void) {
    GLint n=0,major=0,minor=0;
    glGetIntegerv(GL_NUM_EXTENSIONS,&n);
    glGetIntegerv(GL_MAJOR_VERSION,&major);
    glGetIntegerv(GL_MINOR_VERSION,&minor);
    int mask=major>=3 ? (1<<4)|(1<<5) : 0;
    if(major>4 || (major==4 && minor>=2)) mask|=1<<7;
    for(int i=0;i<n;i++) {
        const char *s=(const char *)glGetStringi(GL_EXTENSIONS,i);
        if(!s) continue;
        if(!strcmp(s,"GL_EXT_texture_compression_s3tc")) mask|=(1<<1)|(1<<2)|(1<<3)|(1<<8);
        if(!strcmp(s,"GL_ARB_texture_compression_bptc")) mask|=1<<7;
    }
    return w_int(mask);
}

static unsigned level_size(int fmt,int w,int h) {
    if(fmt==0 || fmt==9) return w*h*(fmt==9 ? 1 : 4);
    return ((w+3)/4)*((h+3)/4)*((fmt==1 || fmt==4 || fmt==8) ? 8 : 16);
}

// raylib's image loader regenerates mipmaps. Preserve each supplied level,
// including partial chains and the single padded block below 4x4.
V w_tu_levels(V handle,V channel,V width,V height,V format,V levels) {
    Assets *a=assets(handle);
    int j=I(channel),w=I(width),h=I(height),fmt=I(format);
    MipChain m;
    if(j<0 || j>=CHANNELS || fmt<0 || fmt>9 || !tu_formats[fmt] || !read_chain(&m,levels,w,h)) return W_FALSE;
    GLint binding,align;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&binding);
    glGetIntegerv(GL_UNPACK_ALIGNMENT,&align);
    glPixelStorei(GL_UNPACK_ALIGNMENT,1);
    GLuint id=0;
    glGenTextures(1,&id);
    glBindTexture(GL_TEXTURE_2D,id);
    bool ok=id!=0;
    int tw=w,th=h;
    for(unsigned i=0;i<m.count && ok;i++) {
        if(level_size(fmt,tw,th)!=m.size[i]) { ok=false; break; }
        if(fmt==0 || fmt==9)
            glTexImage2D(GL_TEXTURE_2D,i,tu_formats[fmt],tw,th,0,fmt==0 ? GL_RGBA : GL_RED,GL_UNSIGNED_BYTE,m.bytes[i]);
        else
            glCompressedTexImage2D(GL_TEXTURE_2D,i,tu_formats[fmt],tw,th,0,m.size[i],m.bytes[i]);
        GLint actual=0;
        glGetTexLevelParameteriv(GL_TEXTURE_2D,i,GL_TEXTURE_WIDTH,&actual);
        if(actual!=tw) ok=false;
        tw=tw>1 ? tw/2 : 1;
        th=th>1 ? th/2 : 1;
    }
    int count=m.count;
    if(ok && count==1 && (w>1 || h>1)) {
        glGenerateMipmap(GL_TEXTURE_2D);
        for(int d=w>h ? w : h;d>1;d/=2) count++;
        GLint last=0;
        glGetTexLevelParameteriv(GL_TEXTURE_2D,count-1,GL_TEXTURE_WIDTH,&last);
        ok=last==1;
    }
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,count-1);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR_MIPMAP_LINEAR);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_REPEAT);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_REPEAT);
    glBindTexture(GL_TEXTURE_2D,binding);
    glPixelStorei(GL_UNPACK_ALIGNMENT,align);
    if(!ok) { if(id) glDeleteTextures(1,&id); return W_FALSE; }
    if(a->pending[j].id) UnloadTexture(a->pending[j]);
    // The engine owns these texture names. raylib only binds and releases them.
    int pixel=fmt==9 ? PIXELFORMAT_UNCOMPRESSED_GRAYSCALE : PIXELFORMAT_UNCOMPRESSED_R8G8B8A8;
    if(fmt>0 && fmt<9) pixel=TU_BLOCK_FORMAT+fmt;
    a->pending[j]=(Texture2D){id,w,h,count,pixel};
    return W_TRUE;
}

static Texture2D map_at(Assets *a,int id,int material,int channel) {
    if(material<0) return a->textures[id][channel];
    Model model=a->models[id].model;
    if(material>=model.materialCount) return (Texture2D){0};
    return model.materials[material].maps[channel].texture;
}

V w_tu_material_count(V handle,V id) {
    return w_int(assets(handle)->models[slot(id)].model.materialCount);
}
V w_tu_map_info(V handle,V id,V material,V channel) {
    int j=I(channel);
    if(j<0 || j>=CHANNELS) return W_NIL;
    Texture2D t=map_at(assets(handle),slot(id),I(material),j);
    if(!t.id || t.id==rlGetTextureIdDefault()) return W_NIL;
    GLint prev,kind=0,compressed=0,bytes=0;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&prev);
    glBindTexture(GL_TEXTURE_2D,t.id);
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_INTERNAL_FORMAT,&kind);
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_COMPRESSED,&compressed);
    int fmt=-1;
    for(int i=0;i<=9;i++) if(kind && tu_formats[i]==(GLenum)kind) fmt=i;
    int count=0;
    for(int i=0;i<t.mipmaps;i++) {
        GLint w=0,h=0,n=0;
        glGetTexLevelParameteriv(GL_TEXTURE_2D,i,GL_TEXTURE_WIDTH,&w);
        glGetTexLevelParameteriv(GL_TEXTURE_2D,i,GL_TEXTURE_HEIGHT,&h);
        if(w==0 || h==0) break;
        if(compressed) glGetTexLevelParameteriv(GL_TEXTURE_2D,i,GL_TEXTURE_COMPRESSED_IMAGE_SIZE,&n);
        else {
            GLint bits=0;
            const GLenum fields[]={GL_TEXTURE_RED_SIZE,GL_TEXTURE_GREEN_SIZE,GL_TEXTURE_BLUE_SIZE,GL_TEXTURE_ALPHA_SIZE};
            for(int c=0;c<4;c++) {
                GLint b=0;
                glGetTexLevelParameteriv(GL_TEXTURE_2D,i,fields[c],&b);
                bits+=b;
            }
            n=w*h*((bits+7)/8);
        }
        bytes+=n;
        count++;
    }
    glBindTexture(GL_TEXTURE_2D,prev);
    V info=w_array_new_empty();
    w_array_push(info,w_int(t.width));
    w_array_push(info,w_int(t.height));
    w_array_push(info,w_int(count));
    w_array_push(info,w_int(fmt));
    w_array_push(info,w_int(bytes));
    w_array_push(info,w_int(t.id));
    return info;
}

V w_tu_mip(V handle,V id,V model,V level) {
    Assets *a=assets(handle);
    int i=slot(id),n=I(level);
    // BASE_LEVEL and MAX_LEVEL belong to the texture, not the material.
    if(model==W_TRUE && n>=0 && a->models[i].map_owners && *a->models[i].map_owners>1) {
        w_raise(w_string("Mip inspection requires a private model"));
        return W_NIL;
    }
    GLint prev;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&prev);
    for(int m=model==W_TRUE ? 0 : -1;m<(model==W_TRUE ? a->models[i].model.materialCount : 0);m++)
        for(int j=0;j<CHANNELS;j++) {
            Texture2D t=map_at(a,i,m,j);
            if(!t.id || t.id==rlGetTextureIdDefault() || t.mipmaps<1) continue;
            glBindTexture(GL_TEXTURE_2D,t.id);
            int top=t.mipmaps-1;
            int pin=n>top ? top : n;
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,n<0 ? 0 : pin);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,n<0 ? top : pin);
        }
    if(model==W_TRUE) a->model_revision[i]++;
    else a->alpha_revision[i]++;
    glBindTexture(GL_TEXTURE_2D,prev);
    return W_NIL;
}
