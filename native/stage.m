// Renders the television and its cabinet with Metal and shows the result in a Blood window, as
// external texture slot 1.
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <stdatomic.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct { float x0, x1, y0, y1, level; } Lit;
typedef struct { float x, v, from_x, from_v, radius, volume, lean, wet; } Drop;
typedef struct { float frame[4], size[2], seconds, dt, knob[2], warm; uint32_t count, tick; float lamps, age; } Look;

extern uint64_t blood_mac_set_external_texture(uint64_t host, uint64_t slot, uint64_t kind, uint64_t object, uint64_t flags);

static const char shaders[] = {
#embed "cabinet.metal.inc"
    ,
#embed "tube.metal.inc"
    , 0
};

static const unsigned char near_heic[] = {
#embed "near.heic"
}, far_heic[] = {
#embed "far.heic"
};

enum { SIGNAL_W = 1536, LINES = 246, SOFT_W = 96, SOFT_H = 72, GLOWS = 4, FRAMES = 3, FILM_W = 1750, FILM_H = 2920 };
static const float CHEEK_X = 6.3f, CHEEK_W = 5.3f, CHEEK_V = 17.7f;      // as in tube.metal.inc

static struct {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLComputePipelineState> signal, linger, soften, halate, survey, haze, spill, seep, bleed;
    id<MTLRenderPipelineState> cabinet, compose, shrink, grow, finish;
    id<MTLTexture> near, far, sig, tail[2], soft, halo, mist, place, facing, spilt, base, film[2], hdr, glow[GLOWS], back[GLOWS], out[FRAMES], out_srgb[FRAMES];
    uint32_t frame;
    float view[4];                // the view the cabinet was last worked out for
    float lit_for;                // how far up the lamps were when `base` was drawn
    _Atomic(double) lamps_on;     // when the plates were ready, 0 until then
} S;

static id<MTLTexture> target(MTLPixelFormat f, NSUInteger w, NSUInteger h, MTLTextureUsage use) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
    d.usage = use | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModePrivate;
    return [S.device newTextureWithDescriptor:d];
}

// A plate is one grey ten-bit picture: its red, green and blue, stacked.
static id<MTLTexture> plate(const unsigned char *bytes, size_t n) {
    @autoreleasepool {
        CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)[NSData dataWithBytesNoCopy:(void *)bytes length:n freeWhenDone:NO], NULL);
        CGImageRef im = CGImageSourceCreateImageAtIndex(src, 0, NULL); CFRelease(src);
        size_t w = CGImageGetWidth(im), h = CGImageGetHeight(im) / 3; uint16_t *px = malloc(w * h * 6);
        CGContextRef c = CGBitmapContextCreate(px, w, h * 3, 16, w * 2, CGImageGetColorSpace(im), kCGImageAlphaNone | kCGBitmapByteOrder16Little);
        CGContextDrawImage(c, CGRectMake(0, 0, w, h * 3), im); CGContextRelease(c); CGImageRelease(im);
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGB10A2Unorm width:w height:h mipmapped:YES];
        d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared;
        id<MTLTexture> t = [S.device newTextureWithDescriptor:d]; uint32_t *row = malloc(w * 4);
        for (size_t y = 0; y < h; y++) {
            const uint16_t *r = px + y * w, *g = r + w * h, *b = g + w * h;
            for (size_t x = 0; x < w; x++) row[x] = (uint32_t)(r[x] >> 6) | (uint32_t)(g[x] >> 6) << 10 | (uint32_t)(b[x] >> 6) << 20 | 3u << 30;
            [t replaceRegion:MTLRegionMake2D(0, y, w, 1) mipmapLevel:0 withBytes:row bytesPerRow:w * 4];
        }
        free(row); free(px);
        id<MTLCommandBuffer> cb = [S.queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        [e generateMipmapsForTexture:t]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return t;
    }
}

uint64_t pong_stage_open(void) {
    @autoreleasepool {
        S.device = MTLCreateSystemDefaultDevice(); S.queue = [S.device newCommandQueue];
        NSError *err = nil; id<MTLLibrary> lib = [S.device newLibraryWithSource:@(shaders) options:nil error:&err];
        if (!lib) { NSLog(@"pong: %@", err); return 0; }
        id<MTLComputePipelineState> (^compute)(NSString *) = ^(NSString *n) { return [S.device newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:nil]; };
        id<MTLRenderPipelineState> (^render)(NSString *, MTLPixelFormat) = ^(NSString *n, MTLPixelFormat f) {
            MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
            d.vertexFunction = [lib newFunctionWithName:@"full"]; d.fragmentFunction = [lib newFunctionWithName:n]; d.colorAttachments[0].pixelFormat = f;
            return [S.device newRenderPipelineStateWithDescriptor:d error:nil];
        };
        S.signal = compute(@"signal"); S.linger = compute(@"linger"); S.soften = compute(@"soften"); S.halate = compute(@"halate"); S.survey = compute(@"survey"); S.haze = compute(@"haze"); S.spill = compute(@"spill"); S.seep = compute(@"seep"); S.bleed = compute(@"bleed");
        S.cabinet = render(@"cabinet", MTLPixelFormatRGBA16Float); S.compose = render(@"compose", MTLPixelFormatRGBA16Float); S.shrink = render(@"shrink", MTLPixelFormatRGBA16Float);
        S.grow = render(@"grow", MTLPixelFormatRGBA16Float); S.finish = render(@"finish", MTLPixelFormatBGRA8Unorm);
        // The room stays dark until its plates are decoded, then the lamps come up.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            S.far = plate(far_heic, sizeof far_heic); S.near = plate(near_heic, sizeof near_heic);
            atomic_store(&S.lamps_on, CACurrentMediaTime());
        });
        MTLTextureUsage rw = MTLTextureUsageShaderWrite;
        S.sig = target(MTLPixelFormatR16Float, SIGNAL_W, LINES, rw);
        for (int i = 0; i < 2; i++) S.tail[i] = target(MTLPixelFormatR16Float, SIGNAL_W, LINES, rw);
        for (int i = 0; i < 2; i++) S.film[i] = target(MTLPixelFormatRGBA16Float, FILM_W, FILM_H, rw);
        S.soft = target(MTLPixelFormatR16Float, SOFT_W, SOFT_H, rw); S.halo = target(MTLPixelFormatR16Float, SOFT_W, SOFT_H, rw);
        S.mist = target(MTLPixelFormatR16Float, 384, LINES, rw);
        return S.compose && S.finish && S.survey;
    }
}

// Fits the textures to the window, and works out what each pixel sees when the view has changed.
static void look_from(const Look *k) {
    NSUInteger w = (NSUInteger)k->size[0], h = (NSUInteger)k->size[1]; bool resized = S.hdr.width != w || S.hdr.height != h;
    if (!resized && !memcmp(S.view, k->frame, sizeof S.view)) return;
    memcpy(S.view, k->frame, sizeof S.view); S.lit_for = -1;
    if (resized) {
        MTLTextureUsage draw = MTLTextureUsageRenderTarget;
        S.hdr = target(MTLPixelFormatRGBA16Float, w, h, draw); S.base = target(MTLPixelFormatRGBA16Float, w, h, draw);
        NSUInteger part = MAX((h + 350) / 700, 2u); S.spilt = target(MTLPixelFormatRGBA16Float, MAX(w / part, 1u), MAX(h / part, 1u), MTLTextureUsageShaderWrite);
        for (NSUInteger i = 0, gw = MAX(w / 2, 1u), gh = MAX(h / 2, 1u); i < GLOWS; i++) {
            gw = MAX(gw / 2, 1u); gh = MAX(gh / 2, 1u);
            S.glow[i] = target(MTLPixelFormatRGBA16Float, gw, gh, draw); S.back[i] = target(MTLPixelFormatRGBA16Float, gw, gh, draw);
        }
        for (int i = 0; i < FRAMES; i++) {
            S.out[i] = target(MTLPixelFormatBGRA8Unorm, w, h, draw | MTLTextureUsagePixelFormatView);
            S.out_srgb[i] = [S.out[i] newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB];
        }
        S.place = target(MTLPixelFormatRGBA32Float, w, h, MTLTextureUsageShaderWrite); S.facing = target(MTLPixelFormatRGBA16Float, w, h, MTLTextureUsageShaderWrite);
    }
    id<MTLCommandBuffer> cb = [S.queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:S.survey]; [e setBytes:k length:sizeof *k atIndex:0]; [e setTexture:S.place atIndex:0]; [e setTexture:S.facing atIndex:1];
    [e dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)]; [e endEncoding]; [cb commit];
}

static void pass(id<MTLCommandBuffer> cb, id<MTLRenderPipelineState> p, id<MTLTexture> to, const Look *k, const Lit *lit, id<MTLTexture> const *in, NSUInteger n) {
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor new];
    d.colorAttachments[0].texture = to; d.colorAttachments[0].loadAction = MTLLoadActionDontCare; d.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:d];
    [e setRenderPipelineState:p]; [e setFragmentBytes:k length:sizeof *k atIndex:0]; [e setFragmentBytes:lit length:k->count * sizeof *lit atIndex:1];
    for (NSUInteger i = 0; i < n; i++) [e setFragmentTexture:in[i] atIndex:i];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
}

// Runs the film on and returns it. The film drains and dries sixty times a second, which is as often as
// anyone can see. Drops are laid on top where they now sit: the moving ones in every frame, the others
// when it has drained from under them.
static id<MTLTexture> bleed(id<MTLComputeCommandEncoder> e, Look k, const Drop *drops, size_t n) {
    static float since; static int side_up; since += k.dt; k.dt = since;
    bool drain = since > 0.011f; if (drain) { since = 0; side_up ^= 1; }
    id<MTLTexture> was = S.film[side_up ^ 1], film = S.film[side_up];
    // Blood keeps to a strip down each cheek; only the strips it has reached need running.
    static float reached[2][2] = { { INFINITY, 0 }, { INFINITY, 0 } };
    for (size_t i = 0; i < n; i++) {
        float *r = reached[drops[i].x > 0], x = fabsf(drops[i].x); r[0] = fminf(r[0], x - 0.35f); r[1] = fmaxf(r[1], x + 0.35f);
    }
    [e setBytes:&k length:sizeof k atIndex:0]; [e setTexture:was atIndex:0]; [e setTexture:film atIndex:1]; [e setComputePipelineState:S.seep];
    for (int side = 0; side < 2 && drain; side++) {
        float sx = FILM_W / (2 * CHEEK_W), half = FILM_W / 2, a = fmaxf((reached[side][0] - CHEEK_X) * sx, 0), b = fminf((reached[side][1] - CHEEK_X) * sx, half);
        if (b <= a) continue;
        uint32_t from = (uint32_t)(a + side * half); [e setBytes:&from length:sizeof from atIndex:1];
        [e dispatchThreads:MTLSizeMake((NSUInteger)(b - a) + 1, FILM_H, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
    }
    [e setTexture:film atIndex:0]; [e setComputePipelineState:S.bleed];
    for (size_t i = 0; i < n; i++) {
        const Drop *d = drops + i; if (!drain && d->x == d->from_x && d->v == d->from_v) continue;
        float reach = d->radius * 1.9f, side = d->x > 0 ? 0.5f : 0, sx = FILM_W / (2 * CHEEK_W), sv = FILM_H / CHEEK_V;
        float ax = fabsf(d->x), bx = fabsf(d->from_x), x0 = (fminf(ax, bx) - reach - CHEEK_X) * sx + side * FILM_W, x1 = (fmaxf(ax, bx) + reach - CHEEK_X) * sx + side * FILM_W;
        float v0 = (fminf(d->v, d->from_v) - reach) * sv, v1 = (fmaxf(d->v, d->from_v) + reach) * sv;
        uint32_t origin[2] = { (uint32_t)fmaxf(x0, side * FILM_W), (uint32_t)fmaxf(v0, 0) };
        if (x1 <= origin[0] || v1 <= origin[1]) continue;
        [e setBytes:d length:sizeof *d atIndex:0]; [e setBytes:origin length:sizeof origin atIndex:1];
        [e dispatchThreads:MTLSizeMake((NSUInteger)x1 - origin[0] + 1, (NSUInteger)v1 - origin[1] + 1, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    }
    return film;
}

uint64_t pong_stage_draw(uint64_t host, const Look *looks, size_t looks_n, const Lit *lit, size_t lit_n, const Drop *drops, size_t drops_n) {
    @autoreleasepool {
        if (looks_n != 1 || lit_n == 0) return 0;
        Look k = looks[0]; k.count = (uint32_t)lit_n; k.tick = S.frame;
        double on = atomic_load(&S.lamps_on); k.lamps = on > 0 ? (float)fmin((CACurrentMediaTime() - on) / 1.1, 1) : 0;
        look_from(&k);
        id<MTLCommandBuffer> cb = [S.queue commandBuffer];
        id<MTLTexture> was = S.tail[S.frame & 1], tail = S.tail[~S.frame & 1];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        void (^run)(id<MTLComputePipelineState>, NSUInteger, NSUInteger) = ^(id<MTLComputePipelineState> p, NSUInteger w, NSUInteger h) {
            [e setComputePipelineState:p]; [e dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
        };
        [e setBytes:&k length:sizeof k atIndex:0]; [e setBytes:lit length:lit_n * sizeof *lit atIndex:1];
        [e setTexture:S.sig atIndex:0]; run(S.signal, SIGNAL_W, LINES);
        [e setTexture:S.mist atIndex:1]; run(S.haze, 384, LINES);
        [e setTexture:was atIndex:1]; [e setTexture:tail atIndex:2]; run(S.linger, SIGNAL_W, LINES);
        [e setTexture:S.soft atIndex:0]; run(S.soften, SOFT_W, SOFT_H);
        [e setTexture:S.halo atIndex:1]; run(S.halate, SOFT_W, SOFT_H);
        [e setTexture:S.place atIndex:0]; [e setTexture:S.facing atIndex:1]; [e setTexture:S.spilt atIndex:2]; run(S.spill, S.spilt.width, S.spilt.height);
        id<MTLTexture> film = bleed(e, k, drops, drops_n);
        [e endEncoding];
        if (S.lit_for != k.lamps) { pass(cb, S.cabinet, S.base, &k, lit, (id<MTLTexture>[]){ S.near, S.far }, 2); S.lit_for = k.lamps; }
        pass(cb, S.compose, S.hdr, &k, lit, (id<MTLTexture>[]){ S.base, S.spilt, S.sig, tail, S.halo, S.place, S.mist, film }, 8);
        for (int i = 0; i < GLOWS; i++) pass(cb, S.shrink, S.glow[i], &k, lit, (id<MTLTexture>[]){ i ? S.glow[i - 1] : S.hdr }, 1);
        id<MTLTexture> up = S.glow[GLOWS - 1];
        for (int i = GLOWS - 2; i >= 0; i--) { pass(cb, S.grow, S.back[i], &k, lit, (id<MTLTexture>[]){ up, S.glow[i] }, 2); up = S.back[i]; }
        int o = S.frame % FRAMES;
        pass(cb, S.finish, S.out[o], &k, lit, (id<MTLTexture>[]){ S.hdr, up }, 2);
        [cb commit]; [cb waitUntilCompleted];                    // Blood's window samples it from its own queue
        S.frame++;
        return blood_mac_set_external_texture(host, 1, 0, (uint64_t)(uintptr_t)(__bridge void *)S.out_srgb[o], 0);
    }
}

uint64_t pong_stage_pointer(uint64_t show) {
    static bool hidden;
    if (hidden == !show) return 1;
    hidden = !show;
    if (hidden) [NSCursor hide]; else [NSCursor unhide];
    return 1;
}
