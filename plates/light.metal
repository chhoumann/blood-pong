// Path-traces the plates: the machine under the bar's lamps, with the television dark.
// bake.swift compiles this after native/cabinet.metal.inc.

struct Cam {
    float4 frame;    // left, bottom, width, height of the picture on the plane z = 0, in inches
    uint2  size;     // whole picture in pixels
    uint2  origin;   // this tile
    uint   sample;   // first sample index
    uint   count;    // samples this pass
    uint   seed;
    uint   mode;     // 0 beauty, 1 albedo, 2 normal
};

constant float LENS = 0.20;      // aperture radius
constant float FOCUS_Z = 0.0;

// ---- random, noise ----------------------------------------------------------------------------
struct Rng { uint s; };
static uint pcg(thread uint &s) { s = s * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737u; return (w >> 22) ^ w; }
static float rnd(thread Rng &r) { return float(pcg(r.s) >> 8) * (1.0 / 16777216.0); }
static float2 rnd2(thread Rng &r) { float a = rnd(r); return float2(a, rnd(r)); }

// ---- lights -----------------------------------------------------------------------------------
struct Light { float3 c; float r; float3 e; };
constant int LIGHTS = 7;
constant Light lights[LIGHTS] = {
    { float3(-21.0, 29.5, 30.0), 3.4, float3(1.00, 0.73, 0.45) * 168.0 },     // the shaded lamp over the machine
    { float3( 66.0, 38.0, 70.0), 9.0, float3(1.00, 0.80, 0.58) * 12.0 },      // the next lamp along the bar
    { float3( 84.0, 22.0, 40.0), 14.0, float3(0.42, 0.52, 0.72) * 1.6 },      // dusk through a side window
    { float3(  4.0, 84.0, 14.0), 26.0, float3(1.00, 0.78, 0.55) * 1.1 },      // lamplight on the ceiling,
    { float3( 10.0, -74.0, 66.0), 28.0, float3(1.00, 0.80, 0.62) * 1.5 },     // and off the floor and the player
    { float3(-45.0, 15.0, -26.5), 1.6, float3(1.00, 0.62, 0.30) * 44.0 },     // sconces on the panelling, out of the picture
    { float3( 48.0, 7.0, -27.0), 1.5, float3(1.00, 0.60, 0.28) * 26.0 },
};

static float hitLight(float3 o, float3 d, float tmax, thread int &idx) {
    float best = tmax; idx = -1;
    for (int i = 0; i < LIGHTS; i++) {
        float3 oc = o - lights[i].c; float b = dot(oc, d), c = dot(oc, oc) - lights[i].r * lights[i].r, h = b * b - c;
        if (h > 0.0) { float t = -b - sqrt(h); if (t > 0.01 && t < best) { best = t; idx = i; } }
    }
    return best;
}

static float blob(float2 p, float2 at, float2 size) { float2 q = (p - at) / size; return exp(-dot(q, q)); }
static float3 roomGlow(float3 d) {   // what a ray that leaves the set sees: a dim, warm room
    float up = d.y * 0.5 + 0.5;
    float3 c = mix(float3(0.030, 0.023, 0.018), float3(0.070, 0.052, 0.036), up);
    if (d.z > 0.2) {                 // behind the player: lit tables, the back bar, a doorway
        float2 q = d.xy / d.z;
        // Lamps down the room, high in the glass: dim, warm and drawn out sideways, so that none of them
        // can be taken for the ball.
        c += float3(1.00, 0.58, 0.25) * (6.5 * blob(q, float2(0.205, 0.468), float2(0.026, 0.0065)) + 4.5 * blob(q, float2(0.120, 0.476), float2(0.018, 0.0055)) + 5.0 * blob(q, float2(-0.500, 0.497), float2(0.028, 0.0065)));
        c += float3(1.00, 0.62, 0.30) * (0.30 * blob(q, float2(-0.27, -0.30), float2(0.20, 0.055)) + 0.20 * blob(q, float2(0.24, -0.33), float2(0.12, 0.045)));
        c += float3(1.00, 0.70, 0.42) * 0.10 * blob(q, float2(0.05, -0.20), float2(0.55, 0.13)) + float3(0.50, 0.62, 0.80) * 0.16 * blob(q, float2(0.50, 0.02), float2(0.035, 0.20));
    }
    return c;
}

// ---- materials --------------------------------------------------------------------------------
struct Mat { float3 base; float3 f0; float rough; float metal; float3 n; float3 brush; float brushAmt; };

constexpr sampler lin(filter::linear, address::clamp_to_zero, mip_filter::linear);

// Fifty years of keys, rings and belt buckles: short straight scuffs scattered over a surface, `size`
// inches apart. Returns how much of one covers `p`, and its own shade.
static float2 hairlines(float2 p, float size, float width, float chance, float salt) {
    float2 c = floor(p / size), best = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 g = c + float2(x, y); float h = hash1(float3(g, salt)); if (h > chance) continue;
        float a = hash1(float3(g, salt + 1.7)) * 3.14159, l = size * (0.05 + 0.17 * hash1(float3(g, salt + 2.9)));
        float2 o = (g + float2(hash1(float3(g, salt + 4.1)), hash1(float3(g, salt + 5.3)))) * size, d = float2(cos(a), sin(a)), q = p - o;
        float u = dot(q, d), v = dot(q, float2(-d.y, d.x));
        float k = smoothstep(width, width * 0.3, abs(v)) * smoothstep(l, l * 0.5, abs(u)); if (k > best.x) best = float2(k, hash1(float3(g, salt + 6.7)));
    }
    return best;
}

static float3 bump(float3 n, float3 g) { return normalize(n - (g - n * dot(g, n))); }

static Mat material(int m, float3 p, float3 n, texture2d<float> logo, texture2d<float> plateInk) {
    Mat a; a.base = float3(0.5); a.f0 = float3(0.04); a.rough = 0.5; a.metal = 0.0; a.n = n; a.brush = float3(0); a.brushAmt = 0.0;
    if (m == M_YELLOW) {
        float2 uv = float2((p.x + 4.0) / 8.0, 1.0 - (p.y - 6.2) / 2.2);
        float tone = fbm(p * float3(0.35, 0.35, 0.35), 3), fine = fbm(p * 5.0, 3);
        a.base = float3(0.90, 0.630, 0.030) * (0.95 + 0.08 * tone);
        float grime = smoothstep(0.50, 0.78, fbm(p * float3(0.9, 0.55, 0.9) + 7.0, 5));
        a.base = mix(a.base, a.base * float3(0.78, 0.68, 0.55), 0.18 * grime);
        a.rough = 0.34 + 0.12 * fine + 0.12 * grime;
        // Wear: grime where hands rest, a few short scuffs low down where keys and rings reach, and the
        // routed edge painted black with the shroud behind it.
        float3 q = slopeSpace(p); bool low = p.z > 0.15 || p.y < CREASE_Y; float2 f = low ? float2(q.x, -20.0 - q.y) : p.xy;
        float open = sdOpening(p.xy);
        float2 off = max(abs(float2(q.x, q.y - 0.5 * (PLATE_T + PLATE_B))) - float2(PLATE_W, 0.5 * (PLATE_B - PLATE_T)), 0.0);
        float hands = mix(exp(-max(open, 0.0) * 1.7) * smoothstep(-2.0, -6.0, p.y) * 0.22, exp(-length(off) * 2.2) * 0.42, smoothstep(0.9, -0.3, p.y - CREASE_Y));
        hands *= 0.35 + 0.9 * fbm(p * 1.7 + 3.0, 4);
        a.base = mix(a.base, a.base * float3(0.60, 0.52, 0.48), saturate(hands)); a.rough = mix(a.rough, 0.24, saturate(hands) * 0.6);
        float2 scuff = hairlines(f, 2.6, 0.012, low ? 0.16 : 0.05, 11.0), rub = hairlines(f, 1.3, 0.008, low ? 0.22 : 0.07, 31.0);
        a.base = mix(a.base, scuff.y > 0.5 ? float3(0.12, 0.065, 0.022) : a.base * 1.2 + 0.03, scuff.x * 0.55);
        a.base = mix(a.base, a.base * 1.12 + 0.01, rub.x * 0.45); a.rough = mix(a.rough, 0.6, max(scuff.x, rub.x * 0.5));
        if (p.y > CREASE_Y && open < 0.10 && p.z < -0.085) { a.base = float3(0.022); a.rough = 0.5; }
        float e = 0.02;                                                    // rolled paint: orange peel
        float h0 = vnoise(p * 9.0), hx = vnoise((p + float3(e, 0, 0)) * 9.0), hy = vnoise((p + float3(0, e, 0)) * 9.0), hz = vnoise((p + float3(0, 0, e)) * 9.0);
        a.n = bump(n, float3(hx - h0, hy - h0, hz - h0) / e * 0.0008);
        if (n.z > 0.9 && uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0) {
            float ink = logo.sample(lin, uv, level(0)).r;
            a.base = mix(a.base, float3(0.0035), ink); a.rough = mix(a.rough, 0.58, ink); a.f0 = mix(a.f0, float3(0.022), ink);
        }
    } else if (m == M_SHROUD) {
        float f = fbm(p * 14.0, 3), dust = fbm(p * float3(1.3, 1.3, 1.3), 4);
        a.base = float3(0.058, 0.057, 0.060) * (0.92 + 0.12 * f) + 0.008 * smoothstep(0.45, 0.8, dust) * max(n.y, 0.0);
        a.rough = 0.46 + 0.06 * f;
    } else if (m == M_FRAME) {
        a.base = float3(0.016, 0.016, 0.018); a.rough = 0.30 + 0.05 * vnoise(p * 40.0);
        a.n = bump(n, float3(vnoise(p * 60.0) - 0.5, vnoise(p * 60.0 + 9.0) - 0.5, 0.0) * 0.05);
    } else if (m == M_TRIM) {
        a.base = float3(0.50, 0.50, 0.51) * (0.92 + 0.10 * fbm(p * 2.0, 3)); a.metal = 0.85; a.rough = 0.34;
    } else if (m == M_GLASS) {
        a.base = float3(0.056, 0.086, 0.104); a.rough = 0.035; a.f0 = float3(0.045);
    } else if (m == M_PLATE) {
        float3 q = slopeSpace(p);
        float2 uv = float2((q.x + 8.0) / 16.0, q.y / 5.0);
        float streak = fbm(float3(q.x * 0.8, q.y * 90.0, 1.0), 4), wear = fbm(float3(q.xy * 0.8, 3.0), 4);
        a.base = float3(0.46, 0.45, 0.435) * (0.72 + 0.42 * streak) * (0.84 + 0.22 * wear); a.metal = 0.62;
        a.rough = 0.26 + 0.14 * wear; a.brush = float3(1, 0, 0); a.brushAmt = 0.20;
        float2 grip = float2(abs(q.x) - KNOB_X, q.y - KNOB_S - 0.15);          // fingers dull the metal round each knob
        float touch = exp(-dot(grip, grip) * 0.75) * (0.4 + 0.8 * fbm(p * 2.6 + 31.0, 4)); a.base *= 1.0 - 0.22 * touch; a.rough += 0.10 * touch;
        float ink = plateInk.sample(lin, uv, level(0)).r;
        if (n.z > 0.3) { a.base = mix(a.base, float3(0.008), ink); a.metal *= 1.0 - ink; a.rough = mix(a.rough, 0.62, ink); a.brushAmt *= 1.0 - ink; }
    } else if (m == M_SCREW) {
        a.base = float3(0.055, 0.052, 0.050); a.metal = 0.6; a.rough = 0.36;
    } else if (m == M_KNOB) {
        float3 q = slopeSpace(p); float3 kq = float3(q.x - sign(q.x) * KNOB_X, q.y - KNOB_S, q.z - 0.075);
        float r = length(kq.xy) + 1e-4;
        float3 radial = normalize(float3(kq.x, 0, 0) + SLOPE_D * kq.y), tang = normalize(cross(SLOPE_N, radial));
        float ring = vnoise(float3(r * 130.0, kq.z * 130.0, 2.0));
        a.base = float3(0.84, 0.825, 0.80) * (0.88 + 0.16 * ring); a.metal = 1.0; a.rough = 0.14; a.brush = tang; a.brushAmt = 0.13;
        if (kq.z < 0.36 && r > 0.44) { a.metal = 0.12; a.rough = 0.30; a.base = float3(0.90, 0.88, 0.85); a.f0 = 0.35; }      // bead-blasted
    } else if (m == M_VINYL) {
        a.base = float3(0.012); a.rough = 0.22 + 0.10 * fbm(p * 3.0, 3);
    } else if (m == M_WOOD) {
        // Walnut-print laminate: long cathedral figure, fine dark pores, a satin topcoat.
        float3 w = abs(n.x) > 0.6 ? float3(p.z, p.y, p.x) : p;
        float warp = fbm(float3(w.x * 0.35, w.y * 0.045, 2.0), 4);
        float rings = 0.5 + 0.5 * sin((w.x * 1.5 + warp * 15.0) * 3.2);
        float pore = smoothstep(0.62, 0.80, vnoise(float3(w.x * 38.0, w.y * 1.6, 4.0)));
        a.base = mix(float3(0.105, 0.044, 0.018), float3(0.205, 0.098, 0.043), rings * 0.75 + 0.25 * fbm(float3(w.x * 6.0, w.y * 0.4, 1.0), 3));
        a.base *= 1.0 - 0.45 * pore; a.rough = 0.38;
    } else if (m == M_WALL) {
        // Walnut boards of uneven width under old varnish, a dark groove between each.
        float c0 = floor(p.x / 6.6), left = -1e3, right = 1e3;
        for (float k = -1.0; k <= 2.0; k += 1.0) { float e = (c0 + k + 0.42 * (hash1(float3(c0 + k, 3.0, 8.0)) - 0.5)) * 6.6; if (e <= p.x) left = max(left, e); else right = min(right, e); }
        float id = floor(left * 10.0), edge = min(p.x - left, right - p.x), x = p.x - left;
        float warp = fbm(float3(x * 0.5, p.y * 0.05, id), 4), figure = 0.5 + 0.5 * sin((x * 1.1 + warp * 11.0) * 4.0 + 1.6 * sin(p.y * 0.07 + id));
        float fibre = fbm(float3(p.x * 9.0, p.y * 0.35, id), 4);
        a.base = mix(float3(0.042, 0.020, 0.010), float3(0.125, 0.062, 0.030), 0.55 * figure + 0.45 * fibre) * (0.75 + 0.5 * hash1(float3(id, 1.0, 2.0)));
        a.base *= mix(0.12, 1.0, smoothstep(0.05, 0.22, edge)); a.rough = 0.36 + 0.12 * fibre;
    } else {
        a.base = float3(0.035, 0.014, 0.012); a.rough = 0.8;
    }
    if (a.metal > 0.0) a.f0 = mix(a.f0, a.base, a.metal);
    return a;
}

// ---- transport --------------------------------------------------------------------------------
static void basis(float3 n, thread float3 &t, thread float3 &b) { float s = copysign(1.0, n.z), a = -1.0 / (s + n.z), c = n.x * n.y * a; t = float3(1.0 + s * n.x * n.x * a, s * c, -s * n.x); b = float3(c, s + n.y * n.y * a, -n.y); }
static float3 fresnel(float3 f0, float c) { return f0 + (1.0 - f0) * pow(saturate(1.0 - c), 5.0); }
static float ggxD(float nh, float a2) { float d = nh * nh * (a2 - 1.0) + 1.0; return a2 / (M_PI_F * d * d); }
static float lam(float c, float a2) { return 2.0 * c / (c + sqrt(a2 + (1.0 - a2) * c * c)); }
static float lum(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

static float3 vndf(float3 v, float a, float2 u) {    // v in tangent space
    float3 h = normalize(float3(a * v.x, a * v.y, v.z)); float l = h.x * h.x + h.y * h.y;
    float3 t1 = l > 0.0 ? float3(-h.y, h.x, 0) / sqrt(l) : float3(1, 0, 0), t2 = cross(h, t1);
    float r = sqrt(u.x), ph = 6.2831853 * u.y, x = r * cos(ph), y = r * sin(ph), s = 0.5 * (1.0 + h.z);
    y = (1.0 - s) * sqrt(1.0 - x * x) + s * y;
    float3 nh = x * t1 + y * t2 + sqrt(max(0.0, 1.0 - x * x - y * y)) * h;
    return normalize(float3(a * nh.x, a * nh.y, max(0.0, nh.z)));
}

// Value (times cosine) and density of scattering v -> l.
static float3 evalBsdf(Mat a, float3 v, float3 l, float ps, thread float &pdf) {
    float nl = dot(a.n, l), nv = max(dot(a.n, v), 1e-3); pdf = 0.0;
    if (nl <= 0.0) return float3(0);
    float3 h = normalize(v + l); float nh = saturate(dot(a.n, h)), vh = saturate(dot(v, h)), al = a.rough * a.rough, a2 = al * al;
    float3 F = fresnel(a.f0, vh); float D = ggxD(nh, a2), Gv = lam(nv, a2), Gl = lam(nl, a2);
    float3 spec = F * D * Gv * Gl / (4.0 * nv);
    float3 diff = a.base * (1.0 - a.metal) * (1.0 - fresnel(a.f0, nl)) * (1.0 - fresnel(a.f0, nv)) * nl / M_PI_F;
    pdf = ps * D * Gv / (4.0 * nv) + (1.0 - ps) * nl / M_PI_F;
    return spec + diff;
}

static float3 trace(float3 o, float3 d, thread Rng &r, texture2d<float> logo, texture2d<float> ink, uint mode) {
    float3 L = 0, T = 1; float lastPdf = -1.0;
    for (int bounce = 0; bounce < 7; bounce++) {
        float t = 0.0; int m = M_NONE, li; bool hit = march(o, d, 260.0, t, m);
        float tl = hitLight(o, d, hit ? t : 1e6, li);
        if (li >= 0) {
            float w = 1.0;
            if (lastPdf > 0.0) {
                float3 oc = lights[li].c - o; float cm = sqrt(max(0.0, 1.0 - lights[li].r * lights[li].r / dot(oc, oc)));
                float pl = 1.0 / (6.2831853 * (1.0 - cm)) / float(LIGHTS); w = lastPdf * lastPdf / (lastPdf * lastPdf + pl * pl);
            }
            if (bounce > 0) L += min(T * lights[li].e * w, bounce > 1 ? 0.5 : 30.0);      // stray paths would leave specks
            break;
        }
        if (!hit) { L += T * roomGlow(d); break; }
        float3 p = o + d * t, n = sceneNormal(p, 0.0012);
        if (dot(n, d) > 0.0) n = normalize(n - 1.02 * dot(n, d) * d);
        Mat a = material(m, p, n, logo, ink);
        if (mode == 1) return a.base; if (mode == 2) return a.n * 0.5 + 0.5;
        if (a.brushAmt > 0.0) {                                       // brushed metal: spread across the grain only
            float2 u = rnd2(r); float g = sqrt(-2.0 * log(max(u.x, 1e-6))) * cos(6.2831853 * u.y);
            float3 across = normalize(cross(a.n, a.brush)); a.n = normalize(a.n + across * clamp(g, -2.5, 2.5) * a.brushAmt);
        }
        float3 v = -d; if (dot(a.n, v) < 0.02) a.n = normalize(a.n + v * (0.02 - dot(a.n, v)));
        a.rough = max(a.rough, bounce > 0 ? 0.36 : 0.03);
        float3 F = fresnel(a.f0, dot(a.n, v)); float sF = lum(F), sD = lum(a.base) * (1.0 - a.metal) * (1.0 - sF);
        float ps = clamp(sF / max(sF + sD, 1e-4), 0.12, 1.0); if (a.metal > 0.99) ps = 1.0;
        float3 po = p + n * 0.003;

        // One light, chosen evenly, weighed against scattering.
        int k = min(int(rnd(r) * LIGHTS), LIGHTS - 1); float3 oc = lights[k].c - po; float d2 = dot(oc, oc), sm = lights[k].r * lights[k].r / d2;
        if (sm < 0.95) {
            float cm = sqrt(1.0 - sm); float2 u = rnd2(r); float ct = 1.0 - u.x * (1.0 - cm), st = sqrt(max(0.0, 1.0 - ct * ct)), ph = 6.2831853 * u.y;
            float3 w = normalize(oc), t1, t2; basis(w, t1, t2); float3 l = normalize(t1 * st * cos(ph) + t2 * st * sin(ph) + w * ct);
            float pl = 1.0 / (6.2831853 * (1.0 - cm)) / float(LIGHTS), pb; float3 f = evalBsdf(a, v, l, ps, pb);
            if (lum(f) > 0.0 && dot(n, l) > 0.0) {
                float far = ct * sqrt(d2) - sqrt(max(0.0, lights[k].r * lights[k].r - d2 * st * st)), ts = 0.0; int ms;
                if (!march(po, l, min(far - 0.01, 240.0), ts, ms)) {
                    float3 c = T * f * lights[k].e / pl * (pl * pl / (pl * pl + pb * pb));
                    L += bounce == 0 ? c : min(c, float3(0.5));
                }
            }
        }
        // Scatter.
        float3 t1, t2; basis(a.n, t1, t2); float3 l; float2 u = rnd2(r);
        if (rnd(r) < ps) { float3 vl = float3(dot(v, t1), dot(v, t2), dot(v, a.n)); float3 h = vndf(vl, a.rough * a.rough, u); float3 hw = t1 * h.x + t2 * h.y + a.n * h.z; l = reflect(-v, hw); }
        else { float q = sqrt(u.x), ph = 6.2831853 * u.y; l = t1 * q * cos(ph) + t2 * q * sin(ph) + a.n * sqrt(max(0.0, 1.0 - u.x)); }
        float pb; float3 f = evalBsdf(a, v, l, ps, pb);
        if (pb <= 1e-6 || dot(n, l) <= 0.0) break;
        T *= f / pb; lastPdf = pb;
        if (bounce > 1) { float q = clamp(max(T.x, max(T.y, T.z)), 0.05, 0.95); if (rnd(r) > q) break; T /= q; }
        o = po; d = l;
    }
    return L;
}

kernel void bake(texture2d<float, access::read_write> acc [[texture(0)]], texture2d<float> logo [[texture(1)]], texture2d<float> ink [[texture(2)]],
                 constant Cam &c [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    uint2 px = g + c.origin; if (px.x >= c.size.x || px.y >= c.size.y) return;
    float3 sum = 0;
    for (uint i = 0; i < c.count; i++) {
        Rng r; r.s = (px.x * 1973u + px.y * 9277u + (c.sample + i) * 26699u + c.seed) | 1u; pcg(r.s); pcg(r.s);
        float2 u = rnd2(r), j; j.x = u.x < 0.5 ? sqrt(2.0 * u.x) - 1.0 : 1.0 - sqrt(2.0 - 2.0 * u.x); j.y = u.y < 0.5 ? sqrt(2.0 * u.y) - 1.0 : 1.0 - sqrt(2.0 - 2.0 * u.y);
        float2 f = (float2(px) + 0.5 + j * 0.95) / float2(c.size);
        float3 at = float3(c.frame.x + f.x * c.frame.z, c.frame.y + (1.0 - f.y) * c.frame.w, FOCUS_Z);
        float2 l = rnd2(r); float lr = LENS * sqrt(l.x), la = 6.2831853 * l.y;
        float3 o = EYE + float3(lr * cos(la), lr * sin(la), 0); float3 d = normalize(at - o);
        o += d * 50.0;                                               // nothing stands between the eye and the cabinet
        float3 s = trace(o, d, r, logo, ink, c.mode);
        if (!any(isnan(s)) && !any(isinf(s))) sum += min(s, float3(40.0));
    }
    acc.write(acc.read(px) + float4(sum, float(c.count)), px);
}
