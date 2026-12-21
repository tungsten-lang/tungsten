// Exercise both directions of the ring under different producer and
// callback block sizes, including wrap, underrun and back pressure.
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include "../native/pcm_ring.h"

static PcmRing q;
enum { TOTAL=1000003 };

static void *producer(void *arg) {
    (void)arg;
    double block[2*827];
    unsigned offset=0;
    while (offset<TOTAL) {
        unsigned n=TOTAL-offset<827 ? TOTAL-offset : 827;
        for (unsigned i=0;i<n;i++) {
            block[2*i]=offset+i+1;
            block[2*i+1]=-block[2*i];
        }
        if (pcm_push(&q,block,n)) offset+=n;
    }
    return NULL;
}

int main(void) {
    float block[2*257];
    assert(!pcm_push(&q,NULL,PCM_FRAMES+1));
    assert(pcm_pull(&q,block,257)==0 && atomic_load(&q.starved)==257);
    pthread_t thread;
    assert(pthread_create(&thread,NULL,producer,NULL)==0);
    unsigned offset=0;
    while (offset<TOTAL) {
        unsigned n=pcm_pull(&q,block,257);
        for (unsigned i=0;i<257;i++) {
            float value=i<n ? offset+i+1 : 0;
            assert(block[2*i]==value && block[2*i+1]==-value);
        }
        offset+=n;
    }
    assert(pthread_join(thread,NULL)==0);
    assert(pcm_queued(&q)==0);
    puts("PASS one million stereo frames in order with concurrent queue reads and writes");
}
