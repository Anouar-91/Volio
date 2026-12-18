#ifndef VOLIO_AUDIO_IO
#define VOLIO_AUDIO_IO
#include <CoreAudio/CoreAudio.h>
#include <stdint.h>
#include <stddef.h>

typedef struct VOSignal VOSignal;
VOSignal *vo_create(int percent, double rate, uint32_t hardwareInputs, uint32_t tapBuffers);
void vo_gain(VOSignal *signal, int percent);
uint64_t vo_cycles(VOSignal *signal);
uint32_t vo_errors(VOSignal *signal);
OSStatus vo_attach(VOSignal *signal, AudioObjectID device);
void vo_release(VOSignal *signal);
void vo_render(VOSignal *signal, const AudioBufferList *input, AudioBufferList *output);
int vo_path(int pid, char *path, uint32_t capacity);
int vo_parent(int pid);
#endif
