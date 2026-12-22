// The television: from the board's signal to light on the glass, set into the lit cabinet.
// Compiled after cabinet.metal.inc, whose geometry it shares.
// ---- shared with stage.m ----------------------------------------------------------------------
struct Lit { float x0, x1, y0, y1, level; };
struct Look {
    float4 frame;      // left, bottom, width, height of the picture on the fascia plane, in inches
    float2 size;       // pixels
    float  seconds;    // since power on
    float  dt;
    float2 knob;       // each knob's turn, radians
    float  warm;       // 0 cold tube, 1 warmed up
    uint   count;
    uint   tick;
    float  lamps;      // how far up the room lights are
    float  age;        // how many times faster than life blood ages
};
constant float4 NEAR = float4(-13.7, -13.3, 27.4, 24.2), FAR = float4(-26.0, -22.0, 52.0, 42.0);      // what the plates cover, in inches

constant float FACE_T = 0.38;      // thickness of the faceplate

// ---- raster -----------------------------------------------------------------------------------
constant int    LINES = 246;
constant float  LINE0 = 16.0, CLOCK0 = 72.0, CLOCKS = 384.0;       // what the signal texture spans
constant float2 PITCH = float2(0.0352, 0.0340);                    // inches per clock, per line
constant float2 MIDDLE = float2(256.5, 139.0);                     // the clock and line at the tube's middle
constant float  SPOT = 0.29;                                       // beam radius in lines
constant float3 P4 = float3(0.74, 0.91, 1.20);                     // white phosphor leans blue
constant float3 P4_TAIL = float3(0.86, 1.0, 0.62);                 // and dies away through yellow-green
constant float  PEAK = 3.3;

constexpr sampler smooth(filter::linear, address::clamp_to_edge), edge0(filter::linear, address::clamp_to_zero);
static float erf_(float x) { float a = abs(x), t = 1.0 + a * (0.278393 + a * (0.230389 + a * (0.000972 + a * 0.078108))); t *= t; t *= t; return copysign(1.0 - 1.0 / t, x); }
static float hash(uint3 p) { uint n = p.x * 1664525u + p.y * 22695477u + p.z * 1013904223u; n = (n ^ (n >> 15)) * 2246822519u; n = (n ^ (n >> 13)) * 3266489917u; return float((n ^ (n >> 16)) >> 8) / 16777216.0; }

// Signal: one row per scan line. The set's video amplifier cannot follow a square edge, and falls
// slower than it rises, so every box smears a little to the right.
kernel void signal(texture2d<float, access::write> out [[texture(0)]], constant Look &k [[buffer(0)]], constant Lit *lit [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    float x = CLOCK0 + (float(g.x) + 0.5) / float(out.get_width()) * CLOCKS, y0 = LINE0 + float(g.y), s = 0.0;
    for (uint i = 0; i < k.count; i++) {
        float cover = clamp(min(lit[i].y1, y0 + 1.0) - max(lit[i].y0, y0), 0.0, 1.0);
        if (cover <= 0.0) continue;
        float rise = 0.5 + 0.5 * erf_((x - lit[i].x0) / 0.42), fall = 0.5 + 0.5 * erf_((x - lit[i].x1) / 0.62);
        float smear = x > lit[i].x1 ? 0.0028 * exp(-(x - lit[i].x1) / 4.0) * smoothstep(lit[i].x1, lit[i].x1 + 1.0, x) : 0.0;
        float peaking = 1.0 + 0.16 * exp(-max(x - lit[i].x0, 0.0) / 0.9);      // the set sharpens each leading edge
        s = max(s, lit[i].level * cover * (rise * (1.0 - fall) * peaking + smear));
    }
    out.write(float4(s), g);
}

// The slow part of the phosphor's glow.
kernel void linger(texture2d<float> now [[texture(0)]], texture2d<float> was [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], constant Look &k [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    out.write(float4(max(now.read(g).r, was.read(g).r * exp(-k.dt / 0.045))), g);
}

// Light scattering in the phosphor itself: a tight blue haze around every stroke.
kernel void haze(texture2d<float> sig [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 g [[thread_position_in_grid]]) {
    float2 n = float2(out.get_width(), out.get_height()); float s = 0.0;
    for (int y = -6; y <= 6; y++) for (int x = -6; x <= 6; x++) {
        float2 at = (float2(g) + 0.5 + float2(x, y)) / n; float r2 = float(x * x + y * y);
        s += sig.sample(edge0, at).r * (0.72 * exp(-r2 / 3.4) / 10.7 + 0.28 * exp(-r2 / 16.0) / 48.0);
    }
    out.write(float4(s), g);
}

// Light in a grid over the tube face, 0.11 inch cells, for everything that is soft.
constant float2 SOFT_HALF = float2(7.04, 5.28);
kernel void soften(texture2d<float, access::write> out [[texture(0)]], constant Look &k [[buffer(0)]], constant Lit *lit [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    float2 n = float2(out.get_width(), out.get_height()), cell = 2.0 * SOFT_HALF / n, a = (float2(g) / n * 2.0 - 1.0) * SOFT_HALF, b = a + cell;
    float s = 0.0;
    for (uint i = 0; i < k.count; i++) {
        float2 p = (float2(lit[i].x0, lit[i].y0) - MIDDLE) * PITCH, q = (float2(lit[i].x1, lit[i].y1) - MIDDLE) * PITCH;
        float2 o = max(min(q, b) - max(p, a), 0.0);
        s += lit[i].level * o.x * o.y / (cell.x * cell.y);
    }
    out.write(float4(s * k.warm), g);
}

// Halation: light leaving a lit spot reflects off the front of the faceplate and lands back on the
// phosphor. Past the critical angle all of it does, which draws a ring around every bright thing.
kernel void halate(texture2d<float> in [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 g [[thread_position_in_grid]]) {
    float2 n = float2(in.get_width(), in.get_height()), cell = 2.0 * SOFT_HALF / n; float s = 0.0, all = 0.0; int R = 18;
    for (int y = -R; y <= R; y++) for (int x = -R; x <= R; x++) {
        int2 p = int2(g) + int2(x, y); if (p.x < 0 || p.y < 0 || p.x >= int(n.x) || p.y >= int(n.y)) continue;
        float r = length(float2(x, y) * cell), tn = r / (2.0 * FACE_T), c = 1.0 / sqrt(1.0 + tn * tn), sn = tn * c * 1.53;
        float ct = sqrt(max(0.0, 1.0 - sn * sn)), rs = (1.53 * c - ct) / (1.53 * c + ct), rp = (c - 1.53 * ct) / (c + 1.53 * ct);
        float F = mix(0.5 * (rs * rs + rp * rp), 1.0, smoothstep(0.96, 1.02, sn));
        s += in.read(uint2(p)).r * F * c * c * c * c;
    }
    for (int y = 0; y < int(n.y); y += 8) for (int x = 0; x < int(n.x); x += 8) all += in.sample(smooth, (float2(x, y) + 4.0) / n).r;
    s *= cell.x * cell.y * 0.34 / (M_PI_F * 4.0 * FACE_T * FACE_T);
    out.write(float4(s + 0.010 * all / (n.x * n.y / 64.0)), g);
}

// ---- blood ------------------------------------------------------------------------------------
// A film on the front of the machine, both cheeks side by side. Red is how thick it lies in inches;
// green how wet it is (1 fresh, 0 dry, then on down to -9, when it has worn away); blue how thick the
// drop was that left it; alpha how surely blood is there at all. src/blood.blood moves the drops.
struct Drop { float x, v, from_x, from_v, radius, volume, lean, wet; };
constant float CHEEK_X = 6.3, CHEEK_W = 5.3, CHEEK_V = 17.7, BEND_V = 12.65, WORN = -9.0;
static float2 cheek(float2 xv) { return float2((xv.x > 0.0 ? 0.5 : 0.0) + 0.5 * (abs(xv.x) - CHEEK_X) / CHEEK_W, xv.y / CHEEK_V); }

kernel void seep(texture2d<float> was [[texture(0)]], texture2d<float, access::write> now [[texture(1)]], constant Look &k [[buffer(0)]], constant uint &from [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    g.x += from;
    float2 n = float2(was.get_width(), was.get_height()), uv = (float2(g) + 0.5) / n;
    float4 c = was.read(g); int2 beside[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };
    float h = c.r, wet = c.g, body = c.b, there = c.a, pull = 0.0, around = 0.0, bodies = 0.0; float2 next = float2(WORN, 0.0);
    for (int i = 0; i < 4; i++) {
        float4 b = was.read(uint2(clamp(int2(g) + beside[i], int2(0), int2(n) - 1)));
        pull += b.a - there; around += 0.25 * (b.r > 0.0 ? b.r : h); bodies += 0.25 * (b.a > 0.05 ? b.b : body); if (b.a > 0.05) next = max(next, b.gb);
    }
    if (there <= 0.0 && pull < 0.004) { now.write(float4(0), g); return; }
    if (there < 0.05) { wet = max(wet, next.x); body = max(body, next.y * 0.9); }

    // Surface tension, while it is fresh: the outline tightens, notches close and square ends turn round.
    float fresh = smoothstep(0.88, 0.96, wet), rate = min(k.dt * 26.0, 0.22);
    there = saturate(there + fresh * rate * (pull + 2.0 * there * (1.0 - there) * (there - 0.5)));
    if (there < 0.01) there = 0.0;

    // Thick blood sags within its outline, much faster than thin, and evens out. Dry paint takes no part.
    float above = was.sample(edge0, uv - float2(0, min(k.dt * 130.0 * h * h / CHEEK_V, 4.0 / n.y))).r, up = was.read(uint2(g.x, max(int(g.y) - 4, 0))).r;
    if (above > 0.0 && up > 0.0) h = above;
    h = mix(h, around, (1.0 - exp(-k.dt * 24.0)) * step(0.5, wet));
    body = mix(body, bodies, (1.0 - exp(-k.dt * 24.0)) * step(0.80, wet));              // runs side by side become one sheet

    // What stays is a skin, domed while it is wet, that dries flat and unevenly, heavier here and there
    // along its edges. It gathers where the plate's top edge holds it up.
    float2 xv = float2(CHEEK_X + fract(uv.x * 2.0) * CHEEK_W, uv.y * CHEEK_V);
    float2 drift = xv * float2(3.4, 0.55); drift.x += 1.3 * vnoise(float3(xv * float2(0.7, 0.5), 31.0));
    float mottle = saturate(1.7 * fbm(float3(drift, uv.x > 0.5 ? 3.0 : 8.0), 4) - 0.35), rim = smoothstep(0.064, 0.022, body) * smoothstep(0.30, 0.75, vnoise(float3(xv * float2(4.0, 1.3), uv.x > 0.5 ? 21.0 : 27.0)));
    float skin = 0.0050 * mix(0.80, 1.50, mottle) + 0.0046 * rim, dome = 0.25 * body * smoothstep(0.80, 0.99, wet);
    if (xv.x < 7.7) skin *= 1.0 + 1.6 * exp(-pow((xv.y - 13.235) / 0.032, 2.0));
    float rest = max(skin, dome) * smoothstep(0.25, 0.75, there);
    h = rest + max(h - rest, 0.0) * exp(-k.dt / 0.60);

    wet -= k.dt * k.age / 42.0;
    now.write(wet < WORN || (there <= 0.0 && h < 0.0006) ? float4(0) : float4(h, wet, body, there), g);
}

kernel void bleed(texture2d<float, access::read_write> film [[texture(0)]], constant Drop &d [[buffer(0)]], constant uint2 &origin [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    uint2 at = origin + g; if (at.x >= film.get_width() || at.y >= film.get_height()) return;
    float2 uv = (float2(at) + 0.5) / float2(film.get_width(), film.get_height()); bool right = uv.x > 0.5;
    float2 p = float2((CHEEK_X + (uv.x - (right ? 0.5 : 0.0)) * 2.0 * CHEEK_W) * (right ? 1.0 : -1.0), uv.y * CHEEK_V);
    float2 a = float2(d.from_x, d.from_v), b = float2(d.x, d.v), ab = b - a; float t = saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-9));
    float2 q = p - mix(a, b, t); float size = d.radius;
    if (d.wet < 0.9 && dot(ab, ab) > 1e-6) size *= mix(0.12, 1.0, pow(t, 0.75));             // a fleck as it lands: round, with a thin tail
    else { q.x -= d.lean * q.y; q.y *= q.y < 0.0 ? 0.55 : 1.10; }                            // a drop: heavy at the bottom, drawn out above, along its path
    float r = length(q) / max(size, 1e-4); if (r >= 1.0) return;
    float4 c = film.read(at); float h = 0.62 * d.radius * (1.0 - r * r);
    // Behind the drop the trail draws in, more in some places than in others.
    float reach = mix(0.56, 0.94, vnoise(float3(p.x * 1.5, p.y * 1.7, 5.0))), stays = smoothstep(reach + 0.05, reach - 0.05, r);
    float wets = c.a > 0.5 ? smoothstep(0.006, 0.026, h) : 1.0;                       // the thin rim of a drop does not soften an old stain
    film.write(float4(max(c.r, h), max(c.g, mix(c.g, d.wet, wets)), max(c.b, h), max(c.a, stays)), at);
}

// What lies on the machine at `p`, painted over `c`, the light leaving the surface underneath. `P` is
// the same place on the plane of the fascia.
static float3 bloodied(float3 c, float4 at, float2 P, texture2d<float> film, float px) {
    int m = int(at.w + 0.5); float3 p = at.xyz; bool lip = P.y > CREASE_Y + 0.35 && abs(sdOpening(P)) < 0.14;
    if (lip) { p = float3(P, 0.0); m = M_YELLOW; }                                      // it wells over the routed edge
    if ((m != M_YELLOW && m != M_PLATE) || abs(p.x) < CHEEK_X || abs(p.x) > CHEEK_X + CHEEK_W) return c;
    float rise = p.y - CREASE_Y; float3 q = slopeSpace(p); float bent = smoothstep(0.30, -0.05, rise);
    float2 xv = float2(p.x, BEND_V + mix(-rise, q.y, bent)); float3 n = normalize(mix(float3(0, 0, 1), SLOPE_N, bent)), T = float3(1, 0, 0), D = cross(n, T);
    D *= sign(-D.y);
    float3 toLamp = float3(-21.0, 29.5, 30.0) - p; float d2 = dot(toLamp, toLamp); float3 l = toLamp / sqrt(d2);
    float4 here = film.sample(edge0, cheek(xv)); float h = here.r, wet = here.g, over = film.sample(edge0, cheek(xv + float2(dot(l, T), dot(l, D)) * 0.055)).r;
    c *= 1.0 - 0.50 * smoothstep(0.012, 0.045, over - h);                              // the shadow a drop throws
    if (px < 0.012 && !any(film.gather(edge0, cheek(xv)) > 0.0)) return c;
    // How much of this pixel the blood covers, from eight places inside it.
    float cover = 0.0; float2 most = 0.0;
    for (int i = 0; i < 8; i++) { float4 f = film.sample(edge0, cheek(xv + px * (float2(i, (i * 5) & 7) / 8.0 - 0.4375))); cover += max(smoothstep(0.34, 0.66, f.a), smoothstep(0.0016, 0.0060, f.r)) / 8.0; most = max(most, f.rg); }
    cover *= smoothstep(WORN, WORN + 1.6, wet);
    if (lip) cover *= smoothstep(-0.035, 0.010, sdOpening(P));                         // and ends where the edge turns in
    if (cover <= 0.0) return c;
    h = max(h, min(most.x, 0.0050));

    float e = max(0.0095, px * 0.7);
    float hx = film.sample(edge0, cheek(xv + float2(e, 0))).r - film.sample(edge0, cheek(xv - float2(e, 0))).r, hv = film.sample(edge0, cheek(xv + float2(0, e))).r - film.sample(edge0, cheek(xv - float2(0, e))).r;
    float2 slope = float2(hx, hv) / (2.0 * e); slope /= max(1.0, length(slope) / 0.9); float3 nn = normalize(n - T * slope.x - D * slope.y), v = normalize(EYE - p);
    float light = min(m == M_YELLOW ? c.r / 0.90 : dot(c, float3(0.4)), 0.8), dry = 1.0 - smoothstep(-0.25, 0.60, wet);
    // Thin, it is a red glass over the paint. Thick, light scatters back out as dark crimson. Dry, it is brown.
    float3 through = exp(-h * mix(float3(215.0, 640.0, 680.0), float3(270.0, 580.0, 660.0), dry)), body = mix(float3(0.115, 0.0032, 0.0030), float3(0.047, 0.0118, 0.0072), dry);
    float3 out = c * through + body * light * saturate(0.35 + 0.65 * dot(nn, l) / max(dot(n, l), 0.2)) * (1.0 - through.g);
    // Its wet skin: the lamp, and the lit room to either side drawn out into long glints.
    float gloss = 1.0 - smoothstep(0.75, 0.10, wet) * 0.94, al = mix(0.40, 0.075, gloss), a2 = al * al; float3 hv2 = normalize(l + v); float nh = saturate(dot(nn, hv2)), nl = saturate(dot(nn, l)), nv = max(dot(nn, v), 0.05);
    float Dn = a2 / (M_PI_F * pow(nh * nh * (a2 - 1.0) + 1.0, 2.0)), F = 0.03 + 0.97 * pow(1.0 - saturate(dot(v, hv2)), 5.0), G = 0.5 / mix(2.0 * nl * nv, nl + nv, al);
    float seen = smoothstep(0.02, 0.10, light) * smoothstep(0.70, 0.98, max(here.a, smoothstep(0.012, 0.030, h))), sheen = 0.03 + 0.97 * pow(1.0 - nv, 5.0);
    float3 r = reflect(-v, nn); float2 look = r.xy / max(r.z, 0.15); float broken = smoothstep(0.22, 0.62, vnoise(float3(xv * float2(2.0, 3.4), 14.0)));
    float3 room = mix(float3(0.05, 0.036, 0.026), float3(0.20, 0.14, 0.09), saturate(nn.y * 0.5 + 0.5));
    room += float3(1.00, 0.74, 0.47) * 13.0 * broken * exp(-pow((look.x + 0.46) / 0.085, 2.0)) * smoothstep(-1.3, -0.3, look.y) * smoothstep(1.9, 0.7, look.y);
    room += float3(0.80, 0.80, 0.85) * 4.0 * broken * exp(-pow((look.x - 0.52) / 0.070, 2.0)) * smoothstep(-1.1, -0.2, look.y) * smoothstep(1.6, 0.6, look.y);
    out += float3(1.00, 0.73, 0.45) * 168.0 * 36.3 / d2 * (F * Dn * G * nl) * seen * gloss + sheen * room * seen * gloss;
    return mix(c, out, cover);
}

struct V { float4 at [[position]]; float2 uv; };
vertex V full(uint i [[vertex_id]]) { float2 p = float2(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0); return { float4(p, 0, 1), float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5) }; }

static float beam(texture2d<float> t, float2 at, float2 foot) {
    float s2 = SPOT * SPOT + 0.16 * foot.y * foot.y, k = 1.0 / sqrt(6.2831853 * s2), v = at.y - LINE0, sum = 0.0; int l0 = int(floor(v - 0.5));
    for (int l = l0 - 1; l <= l0 + 2; l++) { if (l < 0 || l >= LINES) continue; float d = v - float(l) - 0.5; sum += k * exp(-0.5 * d * d / s2) * t.sample(edge0, float2((at.x - CLOCK0) / CLOCKS, (float(l) + 0.5) / float(LINES))).r; }
    return sum;
}

// What each pixel of the machine is, worked out once per window size: where, which way it faces, and
// what it is made of.
kernel void survey(texture2d<float, access::write> place [[texture(0)]], texture2d<float, access::write> facing [[texture(1)]], constant Look &k [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    float2 uv = (float2(g) + 0.5) / k.size; float3 at = float3(k.frame.x + uv.x * k.frame.z, k.frame.y + (1.0 - uv.y) * k.frame.w, 0.0);
    float3 d = normalize(at - EYE); float t = 50.0; int m = M_NONE; bool hit = march(EYE, d, 110.0, t, m); float3 p = EYE + d * t;
    place.write(float4(p, hit ? float(m) : 0.0), g); facing.write(float4(hit ? sceneNormal(p, 0.002) : float3(0, 0, 1), 0), g);
}

// The picture lights the machine: every lit box on the tube is a small lamp. The light is soft, so
// a picture of about seven hundred lines holds it at any window size.
static float3 lamplight(float4 at, float3 n, constant Lit *lit, constant Look &k) {
    int m = int(at.w + 0.5); float3 p = at.xyz, base = 0, f0 = 0.04; float rough = 0.5;
    if (m == M_SHROUD || (m == M_YELLOW && p.z < -0.085)) { base = 0.05; rough = 0.48; } else if (m == M_FRAME) { base = 0.016; rough = 0.30; }
    else if (m == M_TRIM) { f0 = 0.62; rough = 0.30; } else if (m == M_YELLOW) { base = float3(0.90, 0.645, 0.020); rough = 0.40; }
    else if (m == M_PLATE) { f0 = 0.55; rough = 0.42; } else if (m == M_KNOB) { f0 = 0.75; rough = 0.30; } else return 0;
    if (m == M_YELLOW && n.z > 0.95) return 0;                 // faces the player, square on: it cannot see the tube
    float3 v = normalize(EYE - p), sum = 0;
    for (uint i = 0; i < k.count; i++) {
        Lit one = lit[i]; bool net = one.x1 - one.x0 < 1.5;
        if (net) { if (int(one.y0 - 20.0) % 32 != 0) continue; one.y1 += 24.0; one.level *= 0.5; }      // four dashes and their gaps
        float2 a = (float2(one.x0, one.y0) - MIDDLE) * PITCH, b = (float2(one.x1, one.y1) - MIDDLE) * PITCH, c = 0.5 * (a + b), size = b - a;
        float2 q = float2(c.x, -c.y); if (abs(q.x) > TUBE_H.x) continue;
        float3 e = float3(q + TUBE_C, TUBE_Z - 0.3 - dot(q, q) / (2.0 * TUBE_R)), l = e - p; float r2 = dot(l, l); l /= sqrt(r2);
        float nl = dot(n, l), out = -l.z; if (nl <= 0.0 || out <= 0.0) continue;
        float see = 1.0;
        if (p.z > -0.5) { float3 f = p + l * ((p.z + 0.05) / out), h = p + l * ((p.z + 0.72) / out); see = smoothstep(0.12, -0.12, max(sdOpening(f.xy), sdOpening(h.xy))); }
        float soft = dot(size, size) / 12.0, power = one.level * size.x * size.y * out * nl / (r2 + soft) * see;
        float al = rough * rough, wide = min(1.0, al + 0.35 * sqrt(soft / r2)); float3 h = normalize(v + l);
        float nv = max(dot(n, v), 0.02), nh = saturate(dot(n, h)), a2 = wide * wide, D = a2 / (M_PI_F * pow(nh * nh * (a2 - 1.0) + 1.0, 2.0)) * (al * al) / a2;
        float3 F = f0 + (1.0 - f0) * pow(1.0 - saturate(dot(v, h)), 5.0); float g = 0.5 / mix(2.0 * nl * nv, nl + nv, al);
        sum += power * (base * (1.0 - F) / M_PI_F + F * D * g);
    }
    return sum * P4 * PEAK * k.warm;
}
kernel void spill(texture2d<float> place [[texture(0)]], texture2d<float> facing [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], constant Look &k [[buffer(0)]], constant Lit *lit [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    uint2 p = uint2((float2(g) + 0.5) * float2(place.get_width(), place.get_height()) / float2(out.get_width(), out.get_height())); out.write(float4(lamplight(place.read(p), facing.read(p).xyz, lit, k), 1), g);
}

// The machine as the room lights it. It changes only while the lamps come up.
fragment float4 cabinet(V v [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> near [[texture(0)]], texture2d<float> far [[texture(1)]]) {
    constexpr sampler fine(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
    float2 P = float2(k.frame.x + v.uv.x * k.frame.z, k.frame.y + (1.0 - v.uv.y) * k.frame.w);
    float2 un = float2((P.x - NEAR.x) / NEAR.z, 1.0 - (P.y - NEAR.y) / NEAR.w), uf = float2((P.x - FAR.x) / FAR.z, 1.0 - (P.y - FAR.y) / FAR.w);
    float2 e = min(P - NEAR.xy, NEAR.xy + NEAR.zw - P); float w = smoothstep(0.0, 0.5, min(e.x, e.y));
    float3 c = far.sample(fine, uf).rgb; if (w > 0.0) c = mix(c, near.sample(fine, un).rgb, w);
    return float4(4.0 * pow(c, 2.4) * smoothstep(0.0, 1.0, k.lamps), 1.0);
}

fragment float4 compose(V v [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> base [[texture(0)]], texture2d<float> spilt [[texture(1)]],
                        texture2d<float> sig [[texture(2)]], texture2d<float> tail [[texture(3)]], texture2d<float> halo [[texture(4)]],
                        texture2d<float> place [[texture(5)]], texture2d<float> mist [[texture(6)]], texture2d<float> film [[texture(7)]]) {
    float2 P = float2(k.frame.x + v.uv.x * k.frame.z, k.frame.y + (1.0 - v.uv.y) * k.frame.w); float px = k.frame.z / k.size.x;
    float3 c = base.read(uint2(v.at.xy)).rgb;

    float4 here = place.read(uint2(v.at.xy));
    if (int(here.w + 0.5) == M_KNOB) {                         // a filled groove across each knob's top turns with it
        float3 q = slopeSpace(here.xyz); int i = q.x > 0.0 ? 1 : 0; q = float3(q.x - (i ? KNOB_X : -KNOB_X), q.y - KNOB_S, q.z - 0.075);
        float2 along = float2(sin(k.knob[i]), -cos(k.knob[i])); float a = dot(q.xy, along), b = abs(dot(q.xy, float2(-along.y, along.x))), f = px * 0.7;
        float groove = smoothstep(f, -f, b - 0.030) * smoothstep(f, -f, abs(a - 0.265) - 0.125) * step(0.66, q.z);
        c *= 1.0 - 0.90 * groove;
    }
    c = bloodied(c, here, P, film, px);
    c += spilt.sample(smooth, v.uv).rgb;

    float3 d = normalize(float3(P, 0.0) - EYE), C = float3(TUBE_C, TUBE_Z - TUBE_R), oc = EYE - C;
    float b = dot(oc, d), h = b * b - dot(oc, oc) + TUBE_R * TUBE_R;
    if (h > 0.0) {
        float3 p = EYE + d * (-b - sqrt(h)), n = (p - C) / TUBE_R; float mask = saturate(0.5 - sdTube(p.xy) / (px * 1.06));
        if (mask > 0.0) {
            float3 r = refract(d, n, 1.0 / 1.53); float ri = TUBE_R - FACE_T; float3 pc = p - C; float b2 = dot(pc, r); float3 q = p + r * (-b2 - sqrt(max(0.0, b2 * b2 - dot(pc, pc) + ri * ri)));
            float2 f = q.xy - TUBE_C, at = MIDDLE + float2(f.x, -f.y) / PITCH; 
            // A cold tube has little high voltage: the picture is large, soft and dim, and gathers itself.
            at = MIDDLE + (at - MIDDLE) * mix(0.80, 1.0, k.warm);
            // Mains hum bends the lines a little. At 60.05 fields a second it crawls up the picture.
            at.x += 0.22 * sin(6.2831853 * (at.y / 262.0 - k.seconds * 0.05)) + 0.10 * sin(12.566371 * (at.y / 262.0 - k.seconds * 0.05) + 1.0);
            float2 foot = px / PITCH + pow(1.0 - k.warm, 1.5) * float2(16.0, 11.0);
            float now = beam(sig, at, foot) * k.warm * k.warm, was = beam(tail, at, foot) * k.warm * k.warm;
            float2 uh = float2(f.x, -f.y) / SOFT_HALF * 0.5 + 0.5; float g = halo.sample(smooth, uh).r;
            float near_ = mist.sample(edge0, float2((at.x - CLOCK0) / CLOCKS, (at.y - LINE0) / float(LINES))).r * k.warm;
            float3 light = P4 * PEAK * now + float3(0.42, 0.66, 1.45) * PEAK * 0.085 * near_ + P4_TAIL * PEAK * 0.011 * max(was - now, 0.0) + P4 * PEAK * g;
            float fr = 1.0 - (0.045 + 0.955 * pow(1.0 - saturate(dot(n, -d)), 5.0));
            c += light * mask * fr;
        }
    }
    return float4(c, 1.0);
}

// A little light spreads in the eye.
fragment float4 shrink(V v [[stage_in]], texture2d<float> t [[texture(0)]]) {
    float2 o = 1.0 / float2(t.get_width(), t.get_height()); float3 c = t.sample(smooth, v.uv).rgb * 4.0;
    c += t.sample(smooth, v.uv + o * float2(-1, -1)).rgb + t.sample(smooth, v.uv + o * float2(1, -1)).rgb + t.sample(smooth, v.uv + o * float2(-1, 1)).rgb + t.sample(smooth, v.uv + o).rgb;
    return float4(c / 8.0, 1.0);
}
fragment float4 grow(V v [[stage_in]], texture2d<float> t [[texture(0)]], texture2d<float> fine [[texture(1)]]) {
    float2 o = 0.75 / float2(t.get_width(), t.get_height()); float3 c = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) c += t.sample(smooth, v.uv + o * float2(x, y)).rgb * (2.0 - abs(float(x))) * (2.0 - abs(float(y)));
    return float4(fine.sample(smooth, v.uv).rgb + c / 16.0 * 0.85, 1.0);
}

static float3 encode(float3 c) { return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c < 0.0031308); }
fragment float4 finish(V v [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> hdr [[texture(0)]], texture2d<float> glow [[texture(1)]]) {
    float3 c = hdr.read(uint2(v.at.xy)).rgb + glow.sample(smooth, v.uv).rgb * 0.012;
    c *= 0.62; c = c * (2.51 * c + 0.055) / (c * (2.43 * c + 0.59) + 0.14);      // film: deep blacks, slow shoulder
    c = encode(saturate(c));
    uint2 p = uint2(v.at.xy); float d = hash(uint3(p, k.tick)) + hash(uint3(p, k.tick + 7919u)) - 1.0;      // hides 8-bit steps
    return float4(c + d / 255.0, 1.0);
}
