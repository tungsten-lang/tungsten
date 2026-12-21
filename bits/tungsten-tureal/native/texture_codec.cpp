// The engine owns all storage and chooses the target based on the active
// GPU and material channel. The reference codec borrows it for one call.
#include "transcoder/basisu_transcoder.h"
#include "zstd/zstd.h"
#include <algorithm>
#include <cstring>

static void init_codec() {
    static const bool ready = []{ basist::basisu_transcoder_init(); return true; }();
    (void)ready;
}

extern "C" bool tu_transcode(const unsigned char *src, unsigned size, unsigned width, unsigned height,
                             int target, unsigned count, unsigned char **levels, const unsigned *sizes) {
    using Format = basist::transcoder_texture_format;
    const auto fmt = target==7 ? Format::cTFBC7_RGBA :
                     target==3 ? Format::cTFBC3_RGBA : Format::cTFRGBA32;
    init_codec();
    basist::ktx2_transcoder reader;
    if (!reader.init(src,size) || reader.get_width()!=width || reader.get_height()!=height ||
        reader.get_levels()!=count || reader.get_faces()!=1 || reader.get_layers()!=0 ||
        (!reader.is_etc1s() && !reader.is_uastc()) || !reader.start_transcoding()) return false;
    for (unsigned i=0;i<count;++i) {
        unsigned w=std::max(1u,width>>i), h=std::max(1u,height>>i);
        unsigned units=target ? ((w+3)/4)*((h+3)/4) : w*h;
        if (sizes[i]!=units*(target ? 16u : 4u) ||
            !reader.transcode_image_level(i,0,0,levels[i],units,fmt,basist::cDecodeFlagsHighQuality)) return false;
    }
    return true;
}

// The high-level BC5 target in Basis v2.50 hardcodes R/A. The block
// interface lets a glTF normal use R/G and each ORM plane pick its channel.
extern "C" bool tu_uastc_planes(const unsigned char *src,unsigned char *dst,unsigned count,int channel) {
    init_codec();
    for(unsigned i=0;i<count;i++,src+=16) {
        basist::uastc_block block;
        static_assert(sizeof(block)==16);
        std::memcpy(&block,src,16);
        if(channel<0) {
            if(!basist::transcode_uastc_to_bc5(block,dst,true,0,1)) return false;
            dst+=16;
        } else {
            if(!basist::transcode_uastc_to_bc4(block,dst,true,channel)) return false;
            dst+=8;
        }
    }
    return true;
}

extern "C" bool tu_bc7(const unsigned char *src,unsigned char *dst,unsigned width,unsigned height) {
    init_codec();
    basist::color_rgba block[16];
    static_assert(sizeof(block)==64);
    for (unsigned y=0;y<height;y+=4) for (unsigned x=0;x<width;x+=4,src+=16) {
        if (!basist::bc7u::unpack_bc7(src,block)) return false;
        for (unsigned row=0;row<4 && y+row<height;++row)
            std::memcpy(dst+4*((y+row)*width+x),block+4*row,4*std::min(4u,width-x));
    }
    return true;
}

extern "C" bool tu_inflate(const unsigned char *src,unsigned size,unsigned char *dst,unsigned n) {
    return ZSTD_decompress(dst,n,src,size)==n;
}
