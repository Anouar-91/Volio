#include "AudioIO.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {frames=512};
static AudioBufferList *buffers(int n) {
    AudioBufferList *b=calloc(1, sizeof(AudioBufferList)+(n-1)*sizeof(AudioBuffer));
    b->mNumberBuffers=n;
    return b;
}
static AudioBuffer audio(float *data, unsigned channels) {
    return (AudioBuffer){channels,frames*channels*sizeof(float),data};
}
static int near(float a, float b) { return fabsf(a-b)<0.00001f; }

int main(void) {
    float source[2*frames], a[2*frames], b[2*frames], l[frames], r[frames], mic[frames];
    for(int i=0;i<frames;i++) {
        source[i*2]=l[i]=.8f; source[i*2+1]=r[i]=-.4f; mic[i]=.9f;
    }
    VOSignal *web=vo_create(25,48000,0,1), *music=vo_create(75,48000,0,1);
    AudioBufferList *in=buffers(1), *out=buffers(1), *other=buffers(1);
    in->mBuffers[0]=audio(source,2); out->mBuffers[0]=audio(a,2); other->mBuffers[0]=audio(b,2);
    vo_render(web,in,out); vo_render(music,in,other);
    for(int i=0;i<frames;i++) {
        assert(near(a[2*i],.2f) && near(a[2*i+1],-.1f));
        assert(near(b[2*i],.6f) && near(b[2*i+1],-.3f));
    }
    vo_gain(web,0); vo_render(web,in,out); vo_render(music,in,other);
    assert(a[0]>.19f && a[0]<.2f && near(a[1022],0) && near(b[0],.6f));
    for (int i=1;i<frames;i++) assert(a[i*2]<=a[i*2-2]);
    vo_render(web,in,out);
    for (int i=0;i<frames*2;i++) assert(!a[i]);
    vo_gain(web,1000); vo_render(web,in,out);
    assert(near(a[1022],.8f)); assert(vo_cycles(web)==4);
    vo_gain(web,-1); vo_render(web,in,out); assert(near(a[1022],0));
    vo_release(web); vo_release(music);

    VOSignal *stereo=vo_create(50,44100,1,2);
    AudioBufferList *split=buffers(3), *outs=buffers(2);
    split->mBuffers[0]=audio(mic,1);
    split->mBuffers[1]=audio(l,1); split->mBuffers[2]=audio(r,1);
    outs->mBuffers[0]=audio(a,1); outs->mBuffers[1]=audio(b,1);
    vo_render(stereo,split,outs);
    assert(near(a[13],.4f) && near(b[13],-.2f));
    out->mBuffers[0]=audio(a,1);
    vo_render(stereo,split,out); assert(near(a[13],.1f));
    split->mBuffers[1].mDataByteSize=sizeof(float)*4;
    vo_render(stereo,split,out); assert(near(a[3],.1f) && a[4]==0);
    split->mBuffers[1].mData=NULL;
    vo_render(stereo,split,out); assert(a[0]==0 && vo_errors(stereo)==1);
    vo_render(stereo,in,out); assert(vo_errors(stereo)==2 && a[0]==0);
    vo_render(stereo,NULL,NULL); assert(vo_errors(stereo)==3);
    split->mBuffers[1]=audio(l,1); r[1]=NAN;
    vo_render(stereo,split,outs); assert(vo_errors(stereo)==0 && b[1]==0);
    vo_release(stereo);
    assert(!vo_create(25,0,0,1) && !vo_create(25,44100,0,0));
    free(split); free(outs); free(in); free(out); free(other);
    puts("OK • Gains indépendants, muet, rampe, stéréo, mono, isolation des entrées et buffers invalides.");
}
