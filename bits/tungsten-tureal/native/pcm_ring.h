// One game-thread producer and one audio callback. Only completed frames
// cross the release/acquire boundary. The callback never enters Tungsten.
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <stdbool.h>

enum { PCM_FRAMES = 8192, PCM_TARGET = 3840 };
typedef struct {
    float stereo[PCM_FRAMES * 2];
    _Atomic uint64_t written, read, starved;
} PcmRing;

static unsigned pcm_queued(PcmRing *q) {
    uint64_t w = atomic_load_explicit(&q->written,memory_order_relaxed);
    return (unsigned)(w - atomic_load_explicit(&q->read,memory_order_acquire));
}

static bool pcm_push(PcmRing *q,const double *samples,unsigned frames) {
    if (frames > PCM_FRAMES - pcm_queued(q)) return false;
    uint64_t w = atomic_load_explicit(&q->written,memory_order_relaxed);
    for (unsigned i=0;i<frames;i++) {
        unsigned j = 2*((w+i) % PCM_FRAMES);
        q->stereo[j] = (float)samples[2*i];
        q->stereo[j+1] = (float)samples[2*i+1];
    }
    atomic_store_explicit(&q->written,w+frames,memory_order_release);
    return true;
}

static unsigned pcm_pull(PcmRing *q,float *samples,unsigned frames) {
    uint64_t r = atomic_load_explicit(&q->read,memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&q->written,memory_order_acquire);
    unsigned n = w-r < frames ? (unsigned)(w-r) : frames;
    unsigned pos = r % PCM_FRAMES;
    unsigned first = n < PCM_FRAMES-pos ? n : PCM_FRAMES-pos;
    memcpy(samples,q->stereo+2*pos,2*first*sizeof(float));
    if (first<n) memcpy(samples+2*first,q->stereo,2*(n-first)*sizeof(float));
    if (n<frames) {
        memset(samples+2*n,0,2*(size_t)(frames-n)*sizeof(float));
        atomic_fetch_add_explicit(&q->starved,frames-n,memory_order_relaxed);
    }
    atomic_store_explicit(&q->read,r+n,memory_order_release);
    return n;
}
