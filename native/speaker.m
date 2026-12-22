// Plays the board's three sounds, each on its own voice so that one never cuts another short.
#import <AVFoundation/AVFoundation.h>
#include <stdint.h>
#include <string.h>

enum { CUES = 3 };
static AVAudioEngine *engine;
static AVAudioPlayerNode *voice[CUES];
static AVAudioPCMBuffer *sound[CUES];

uint64_t pong_speaker_open(void) {
    @autoreleasepool {
        engine = [AVAudioEngine new];
        AVAudioFormat *mono = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:1];
        for (int i = 0; i < CUES; i++) { voice[i] = [AVAudioPlayerNode new]; [engine attachNode:voice[i]]; [engine connect:voice[i] to:engine.mainMixerNode format:mono]; }
        // A small hardware buffer: the click must land with the bounce.
        UInt32 frames = 256; AudioUnitSetProperty(engine.outputNode.audioUnit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, sizeof frames);
        return [engine startAndReturnError:nil];
    }
}

uint64_t pong_speaker_load(uint64_t cue, const float *samples, size_t n) {
    @autoreleasepool {
        if (cue >= CUES || !voice[cue]) return 0;
        sound[cue] = [[AVAudioPCMBuffer alloc] initWithPCMFormat:[voice[cue] outputFormatForBus:0] frameCapacity:(AVAudioFrameCount)n];
        sound[cue].frameLength = (AVAudioFrameCount)n; memcpy(sound[cue].floatChannelData[0], samples, n * sizeof *samples);
        return 1;
    }
}

uint64_t pong_speaker_play(uint64_t cue) {
    @autoreleasepool {
        if (cue >= CUES || !sound[cue]) return 0;
        // Changing the output device stops the engine; the next sound starts it again.
        if (!engine.isRunning && ![engine startAndReturnError:nil]) return 0;
        [voice[cue] scheduleBuffer:sound[cue] atTime:nil options:AVAudioPlayerNodeBufferInterrupts completionHandler:nil];
        if (!voice[cue].isPlaying) [voice[cue] play];
        return 1;
    }
}
