#include "pcm_ring.h"

static PcmRing output;
static AudioStream stream;
static bool connected, started, monitor_silent;
static _Atomic uint64_t signal_frames;

static void deliver_pcm(void *buffer,unsigned frames) {
    unsigned n=pcm_pull(&output,buffer,frames);
    const float *pcm=buffer;
    unsigned signal=0;
    for(unsigned i=0;i<n;i++)
        signal+=pcm[2*i]!=0.f || pcm[2*i+1]!=0.f;
    atomic_fetch_add_explicit(&signal_frames,signal,memory_order_relaxed);
    // Keep the score, queue and stereo device active during quiet profiling.
    if(monitor_silent) memset(buffer,0,frames*2*sizeof(float));
}

V w_tu_audio_open(V quiet) {
    if (connected) return W_TRUE;
    InitAudioDevice();
    if (!IsAudioDeviceReady()) return W_FALSE;
    stream=LoadAudioStream(48000,32,2);
    if (!IsAudioStreamValid(stream)) {
        CloseAudioDevice();
        return W_FALSE;
    }
    atomic_store(&output.read,0);
    atomic_store(&output.written,0);
    atomic_store(&output.starved,0);
    atomic_store(&signal_frames,0);
    monitor_silent=quiet==W_TRUE;
    SetAudioStreamCallback(stream,deliver_pcm);
    connected=true;
    return W_TRUE;
}

V w_tu_audio_need(void) {
    if (!connected) return w_int(0);
    unsigned n=pcm_queued(&output);
    return w_int(n<PCM_TARGET ? PCM_TARGET-n : 0);
}

V w_tu_audio_push(V samples) {
    if (!connected || !w_is_array(samples)) return W_FALSE;
    WArray *a=w_as_array(samples);
    if (a->ebits!=-64 || a->size<=0 || a->size%2) return W_FALSE;
    if (!pcm_push(&output,(double *)a->slots+a->start,a->size/2)) return W_FALSE;
    if (!started) {
        PlayAudioStream(stream);
        started=true;
    }
    return W_TRUE;
}

V w_tu_audio_starved(void) {
    return w_int(atomic_load(&output.starved));
}

V w_tu_audio_played(void) {
    return w_int(atomic_load(&output.read));
}

V w_tu_audio_signal(void) {
    return w_int(atomic_load(&signal_frames));
}

V w_tu_audio_close(void) {
    if (connected) {
        if (started) StopAudioStream(stream);
        UnloadAudioStream(stream);
        CloseAudioDevice();
        started=connected=false;
    }
    return W_NIL;
}

