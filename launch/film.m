// The film rig: the game's own stage, drawing into frames for ffmpeg instead of a window.
#include "stage.m"
#include <stdio.h>
#include <unistd.h>

static double shots[64][8]; static int shots_n; static FILE *out, *log_file;

double pong_film_arg(uint64_t i) { static const char *n[] = { "MODE", "SEED", "SIZE", "SEEDS" }; const char *v = getenv(n[i]); return v ? atof(v) : 0; }

// Shot list: when in the match, seconds, the camera's centre x, y and height in inches, the room lights
// at the start and the end, and what the television shows.
uint64_t pong_film_shots(void) {
    FILE *f = fopen(getenv("SHOTS"), "r"); char line[512];
    while (f && fgets(line, sizeof line, f)) {
        if (line[0] == '#' || line[0] == '\n') continue;
        double *s = shots[shots_n]; if (sscanf(line, "%lf %lf %lf %lf %lf %lf %lf %lf", s, s + 1, s + 2, s + 3, s + 4, s + 5, s + 6, s + 7) == 8) shots_n++;
    }
    if (f) fclose(f);
    return shots_n;
}
double pong_film_shot(uint64_t i, uint64_t field) { return shots[i][field]; }

uint64_t pong_film_log(const uint8_t *s, size_t n) { if (!log_file) log_file = fopen(getenv("LOG"), "w"); fwrite(s, 1, n, log_file); fputc('\n', log_file); fflush(log_file); return 1; }

uint64_t pong_film_ready(void) { while (atomic_load(&S.lamps_on) == 0) usleep(2000); atomic_store(&S.lamps_on, 1.0); return 1; }

// Hands the frame just drawn to ffmpeg, which halves it: every pixel of film is four of the stage's.
uint64_t pong_film_keep(void) { @autoreleasepool {
    id<MTLTexture> t = S.out[(S.frame - 1) % FRAMES]; NSUInteger w = t.width, h = t.height; static id<MTLBuffer> b; if (!b || b.length != w * h * 4) b = [S.device newBufferWithLength:w * h * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [S.queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:w * 4 destinationBytesPerImage:w * h * 4]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    if (!out) { char cmd[1024]; snprintf(cmd, sizeof cmd, "ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s %lux%lu -r 60 -i - -vf 'scale=iw/2:ih/2:flags=area' -c:v libx264 -preset veryfast -crf 8 -pix_fmt yuv444p '%s'", w, h, getenv("OUT")); out = popen(cmd, "w"); }
    return fwrite(b.contents, 1, w * h * 4, out) == w * h * 4; } }
uint64_t pong_film_wrap(void) { return out ? pclose(out) == 0 : 1; }
uint64_t pong_film_wav(uint64_t cue, const float *s, size_t n) { char p[512]; snprintf(p, sizeof p, "%s/cue%llu.f32", getenv("WORK"), cue); FILE *f = fopen(p, "wb"); fwrite(s, 4, n, f); fclose(f); return n; }
uint64_t pong_film_lamps(double level) { atomic_store(&S.lamps_on, CACurrentMediaTime() - 1.1 * level); return 1; }
