#include "AudioIO.h"
#include <libproc.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// Seul le thread Core Audio modifie l'état de la rampe. Les échanges avec le
// contrôleur sont atomiques. Pas d'allocation, d'ARC ou de verrou dans l'IOProc.
struct VOSignal {
    _Atomic int level;
    _Atomic uint64_t cycles;
    _Atomic uint32_t errors;
    float current, goal, step;
    uint32_t remaining, rampFrames, offset, taps;
    AudioDeviceIOProcID proc;
    AudioObjectID device;
    bool started;
};

static int bounded(int percent) { return percent < 0 ? 0 : percent > 100 ? 100 : percent; }

VOSignal *vo_create(int percent, double rate, uint32_t hardwareInputs, uint32_t tapBuffers) {
    if ((tapBuffers != 1 && tapBuffers != 2) || hardwareInputs > 512 ||
        !(rate >= 8000 && rate <= 768000)) return NULL;
    VOSignal *s = calloc(1,sizeof(*s));
    if (!s) return NULL;
    atomic_init(&s->level,bounded(percent));
    atomic_init(&s->cycles,0);
    atomic_init(&s->errors,0);
    s->goal = s->current = bounded(percent) / 100.f;
    s->rampFrames = (uint32_t)(rate * 0.008);
    s->offset = hardwareInputs;
    s->taps = tapBuffers;
    return s;
}

void vo_gain(VOSignal *s, int percent) {
    atomic_store_explicit(&s->level, bounded(percent), memory_order_relaxed);
}
uint64_t vo_cycles(VOSignal *s) { return atomic_load_explicit(&s->cycles, memory_order_relaxed); }
uint32_t vo_errors(VOSignal *s) { return atomic_load_explicit(&s->errors, memory_order_relaxed); }

typedef struct {
    float *samples;
    uint32_t stride, count;
} Plane;

static Plane plane(const AudioBuffer *b, unsigned channel) {
    Plane p = {0};
    if (!b->mData || b->mNumberChannels <= channel || b->mNumberChannels > 1024) return p;
    uint32_t count = b->mDataByteSize / sizeof(float) / b->mNumberChannels;
    if (!count) return p;
    p.samples = (float *)b->mData + channel;
    p.stride = b->mNumberChannels;
    p.count = count;
    return p;
}

// Entrées physiques éventuelles désactivées et ignorées. Seuls les derniers
// buffers, vérifiés lors de la création du périphérique, appartiennent au tap.
void vo_render(VOSignal *s, const AudioBufferList *input, AudioBufferList *output) {
    atomic_fetch_add_explicit(&s->cycles,1,memory_order_relaxed);
    if (!output) goto invalid;
    for (unsigned i=0; i<output->mNumberBuffers; ++i) {
        AudioBuffer *b = &output->mBuffers[i];
        if (b->mData) memset(b->mData,0,b->mDataByteSize);
    }
    if (!input || input->mNumberBuffers != s->offset+s->taps || !output->mNumberBuffers) goto invalid;
    const AudioBuffer *source = &input->mBuffers[s->offset];
    if (s->taps == 1 ? source->mNumberChannels != 2 :
        (source->mNumberChannels != 1 || source[1].mNumberChannels != 1)) goto invalid;
    Plane left = plane(source,0);
    Plane right = s->taps == 1 ? plane(source,1) : plane(source+1,0);
    Plane outL = plane(output->mBuffers,0);
    bool mono = outL.stride == 1 && output->mNumberBuffers == 1;
    Plane outR = mono ? outL : outL.stride >= 2 ? plane(output->mBuffers,1) :
                 output->mNumberBuffers >= 2 ? plane(&output->mBuffers[1],0) : (Plane){0};
    if (!left.samples || !right.samples || !outL.samples || !outR.samples) goto invalid;
    uint32_t n=left.count;
    if (right.count<n) n=right.count;
    if (outL.count<n) n=outL.count;
    if (outR.count<n) n=outR.count;
    float target=atomic_load_explicit(&s->level,memory_order_relaxed)/100.f;
    if (target!=s->goal) {
        s->goal=target;
        s->remaining=s->rampFrames;
        s->step=(s->goal-s->current)/s->remaining;
    }
    if (s->current!=0 || s->remaining!=0) {
        for (uint32_t i=0; i<n; ++i) {
            if (s->remaining) {
                s->current+=s->step;
                if (--s->remaining==0) s->current=s->goal;
            }
            float l=left.samples[i*left.stride], r=right.samples[i*right.stride];
            if (!isfinite(l)) l=0;
            if (!isfinite(r)) r=0;
            outL.samples[i*outL.stride]=(mono ? 0.5f*(l+r) : l)*s->current;
            if (!mono) outR.samples[i*outR.stride]=r*s->current;
        }
    }
    atomic_store_explicit(&s->errors,0,memory_order_relaxed);
    return;
invalid:
    atomic_fetch_add_explicit(&s->errors,1,memory_order_relaxed);
}

static OSStatus play(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *in,
                     const AudioTimeStamp *inTime, AudioBufferList *out,
                     const AudioTimeStamp *outTime, void *client) {
    (void)device; (void)now; (void)inTime; (void)outTime;
    vo_render(client,in,out);
    return noErr;
}

OSStatus vo_attach(VOSignal *s, AudioObjectID device) {
    s->device=device;
    OSStatus status=AudioDeviceCreateIOProcID(device,play,s,&s->proc);
    if (status!=noErr) return status;
    if (s->offset) {
        const UInt32 count=s->offset+s->taps;
        const UInt32 size=(UInt32)offsetof(AudioHardwareIOProcStreamUsage,mStreamIsOn)+count*sizeof(UInt32);
        AudioHardwareIOProcStreamUsage *usage=calloc(1,size);
        if (!usage) return kAudioHardwareUnspecifiedError;
        usage->mIOProc=(void *)s->proc;
        usage->mNumberStreams=count;
        for (unsigned i=s->offset; i<count; ++i) usage->mStreamIsOn[i]=1;
        AudioObjectPropertyAddress addr={kAudioDevicePropertyIOProcStreamUsage,
                                         kAudioObjectPropertyScopeInput,kAudioObjectPropertyElementMain};
        status=AudioObjectSetPropertyData(device,&addr,0,NULL,size,usage);
        free(usage);
        if (status!=noErr) return status;
    }
    status=AudioDeviceStart(device,s->proc);
    s->started=(status==noErr);
    return status;
}
void vo_release(VOSignal *s) {
    if (!s) return;
    if (s->proc) {
        if (s->started) AudioDeviceStop(s->device,s->proc);
        OSStatus status=AudioDeviceDestroyIOProcID(s->device,s->proc);
        // Une désinscription en échec ne doit jamais laisser un callback
        // actif avec un pointeur déjà libéré.
        if (status!=noErr && status!=kAudioHardwareBadDeviceError) return;
    }
    free(s);
}

int vo_path(int pid, char *path, uint32_t capacity) { return proc_pidpath(pid,path,capacity); }
int vo_parent(int pid) {
    struct proc_bsdinfo info={0};
    return proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info))==(int)sizeof(info) ?
        (int)info.pbi_ppid : 0;
}
