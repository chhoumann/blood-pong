// The machine as geometry: what the plates are rendered from, and what the picture lights as you
// play. Inches, measured from the middle of the opening on the front of the yellow fascia: x right,
// y up, z toward the player.
#include <metal_stdlib>
using namespace metal;

constant float3 EYE = float3(0.0, 1.2, 62.0);

// ---- dimensions -------------------------------------------------------------------------------
constant float OPEN_TOP = 5.90, OPEN_BOT = -5.70, OPEN_TW = 8.25, OPEN_BW = 7.35, OPEN_R = 1.15;
constant float2 TUBE_C = float2(0.0, -0.35);
constant float2 TUBE_H = float2(6.20, 4.65);     // visible half size of the glass
constant float  TUBE_R = 24.0;                   // faceplate curvature
constant float  TUBE_Z = -2.55;                  // apex of the glass
constant float2 BEZ_H = float2(6.95, 5.40);
constant float  BEZ_Z = -2.45;                   // front of the set's plastic frame
constant float  CREASE_Y = -6.75;
constant float  HOOD_Y = 9.35;
constant float  SIDE_X = 11.6;
constant float3 SLOPE_N = float3(0.0, 0.70710678, 0.70710678);
constant float3 SLOPE_D = float3(0.0, -0.70710678, 0.70710678);  // down the slope, toward the player
constant float  SLOPE_LEN = 5.0;
constant float  PLATE_W = 7.70, PLATE_T = 0.62, PLATE_B = 4.34;  // half width, near and far edge along the slope
constant float  KNOB_X = 5.15, KNOB_S = 2.72;

enum { M_NONE, M_YELLOW, M_SHROUD, M_FRAME, M_TRIM, M_GLASS, M_PLATE, M_KNOB, M_SCREW, M_VINYL, M_WOOD, M_WALL, M_FLOOR };

// ---- noise ------------------------------------------------------------------------------------
static float hash1(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
static float vnoise(float3 p) {
    float3 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(mix(mix(hash1(i), hash1(i + float3(1,0,0)), f.x), mix(hash1(i + float3(0,1,0)), hash1(i + float3(1,1,0)), f.x), f.y),
               mix(mix(hash1(i + float3(0,0,1)), hash1(i + float3(1,0,1)), f.x), mix(hash1(i + float3(0,1,1)), hash1(i + float3(1,1,1)), f.x), f.y), f.z);
}
static float fbm(float3 p, int n) { float a = 0.5, s = 0.0, t = 0.0; for (int i = 0; i < n; i++) { s += a * vnoise(p); t += a; a *= 0.5; p = p * 2.03 + 17.1; } return s / t; }

// ---- distance fields --------------------------------------------------------------------------
static float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
static float smax(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return max(a, b) + h * h * k * 0.25; }
static float sdBox(float3 p, float3 b, float r) { float3 q = abs(p) - b + r; return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - r; }
static float sdBox2(float2 p, float2 b, float r) { float2 q = abs(p) - b + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }

// The trapezoid opening with round corners.
static float sdOpening(float2 p) {
    float r = OPEN_R;
    float cy = 0.5 * (OPEN_TOP + OPEN_BOT), hy = 0.5 * (OPEN_TOP - OPEN_BOT);
    p.y -= cy; p.x = abs(p.x);
    float r1 = OPEN_BW - r, r2 = OPEN_TW - r; hy -= r;     // iq's isosceles trapezoid, shrunk and re-rounded
    float2 k1 = float2(r2, hy), k2 = float2(r2 - r1, 2.0 * hy);
    float2 ca = float2(p.x - min(p.x, p.y < 0.0 ? r1 : r2), abs(p.y) - hy);
    float2 cb = p - k1 + k2 * clamp(dot(k1 - p, k2) / dot(k2, k2), 0.0, 1.0);
    float s = (cb.x < 0.0 && ca.y < 0.0) ? -1.0 : 1.0;
    return s * sqrt(min(dot(ca, ca), dot(cb, cb))) - r;
}

// The visible outline of the faceplate: sides bow outward, corners round.
static float sdTube(float2 p) {
    p -= TUBE_C;
    float2 b = TUBE_H + float2(0.16 * (1.0 - pow(p.y / TUBE_H.y, 2.0)), 0.14 * (1.0 - pow(p.x / TUBE_H.x, 2.0)));
    return sdBox2(p, b, 1.05) * 0.97;
}

static float glassZ(float2 p) { p -= TUBE_C; return TUBE_Z - TUBE_R + sqrt(max(TUBE_R * TUBE_R - dot(p, p), 0.0)); }

static float3 slopeSpace(float3 p) { p.y -= CREASE_Y; return float3(p.x, dot(p, SLOPE_D), dot(p, SLOPE_N)); }  // x, along, above

static float sdKnob(float3 q) {   // q: x, along, above, centred on the knob
    float r = length(q.xy), h = q.z;
    float skirt = smax((r - mix(0.72, 0.47, clamp((h - 0.05) / 0.30, 0.0, 1.0))) * 0.76, abs(h - 0.18) - 0.18, 0.03);
    float side = 0.43 - 0.020 * clamp((h - 0.30) / 0.50, 0.0, 1.0);
    float body = smax(r - side, abs(h - 0.42) - 0.38, 0.05);
    float dish = length(float3(q.xy, h - 2.62)) - 1.86;        // the turned hollow in the top
    body = smax(body, -dish, 0.02);
    return min(skirt, body);
}

struct Surf { float d; int m; };
static void add(thread Surf &s, float d, int m) { if (d < s.d) { s.d = d; s.m = m; } }

static Surf scene(float3 p) {
    Surf s = { 1e5, M_NONE };
    float open = sdOpening(p.xy);

    // Fascia: a three-quarter inch board with the opening routed out and its edge eased.
    float board = max(max(abs(p.x) - SIDE_X, p.y - HOOD_Y - 1.0), max(CREASE_Y - 0.02 - p.y, abs(p.z + 0.375) - 0.375));
    // One sheet of laminate runs down it and bends out over the control panel.
    float3 q = slopeSpace(p);
    float slope = max(max(abs(p.x) - SIDE_X, abs(q.y - SLOPE_LEN * 0.5) - SLOPE_LEN * 0.5), abs(q.z + 0.4) - 0.4);
    add(s, max(smin(smax(board, -open, 0.10), slope, 0.20), abs(p.x) - SIDE_X), M_YELLOW);

    // Shroud: four flat black boards from behind the opening back to the television.
    if (p.z < 0.3) {
        float t = clamp((-0.70 - p.z) / (-0.70 - BEZ_Z), 0.0, 1.0);
        float yt = mix(OPEN_TOP + 0.12, TUBE_C.y + BEZ_H.y + 0.02, t), yb = mix(OPEN_BOT - 0.12, TUBE_C.y - BEZ_H.y - 0.02, t);
        float k = clamp((p.y - OPEN_BOT) / (OPEN_TOP - OPEN_BOT), -0.1, 1.1);
        float xs = mix(mix(OPEN_BW, OPEN_TW, k) + 0.12, BEZ_H.x + 0.02, t);
        float in = max(abs(p.x) - xs, max(p.y - yt, yb - p.y));
        float wall = max(-in * 0.80, max(p.z + 0.72, BEZ_Z - 1.2 - p.z));
        wall = max(wall, max(abs(p.x) - 10.5, abs(p.y) - 7.5));
        add(s, wall, M_SHROUD);

        // The set: satin plastic frame, a bevelled metal trim, a dished mask, then the glass.
        float2 q = p.xy - TUBE_C;
        float outer = sdBox2(q, BEZ_H, 0.35), tube = sdTube(p.xy);
        float face = mix(glassZ(p.xy) + 0.07, BEZ_Z - 0.02, smoothstep(0.0, 0.60, tube));      // dished in to the glass
        float frame = max(max(outer, -tube), (p.z - face) * 0.36);
        add(s, max(frame, BEZ_Z - 1.6 - p.z), M_FRAME);
        add(s, sdBox2(float2(outer + 0.17, p.z - BEZ_Z), float2(0.125, 0.10), 0.055), M_TRIM);
        float gl = length(p - float3(TUBE_C, TUBE_Z - TUBE_R)) - TUBE_R;
        add(s, max(gl, tube - 0.25), M_GLASS);
    } else if (abs(p.x) < 10.0 && p.y > CREASE_Y) s.d = min(s.d, p.z - 0.2);     // do not step past the recess

    // The plate on the slope, its screws and knobs.
    if (q.z > -0.5 && q.z < 1.5) {
        float plate = sdBox(q - float3(0.0, 0.5 * (PLATE_T + PLATE_B), 0.02), float3(PLATE_W, 0.5 * (PLATE_B - PLATE_T), 0.055), 0.03);
        float2 sc = float2(abs(q.x), q.y);
        float2 c0 = float2(PLATE_W - 0.36, PLATE_T + 0.34), c1 = float2(PLATE_W - 0.36, PLATE_B - 0.34);
        float2 c2 = float2(0.0, PLATE_T + 0.34), c3 = float2(0.0, PLATE_B - 0.34);
        float2 c = c0; float dm = length(sc - c0);
        if (length(sc - c1) < dm) { c = c1; dm = length(sc - c1); }
        if (length(sc - c2) < dm) { c = c2; dm = length(sc - c2); }
        if (length(sc - c3) < dm) { c = c3; dm = length(sc - c3); }
        add(s, plate, M_PLATE);
        float3 sq = float3(sc - c, q.z - 0.075);
        float head = max(length(float3(sq.xy, sq.z + 0.20)) - 0.265, -sq.z);
        float ang = hash1(float3(c + (q.x < 0.0 ? 3.7 : 0.0), 1.0)) * 3.14159;
        float2 ax = float2(cos(ang), sin(ang)), rq = float2(dot(sq.xy, ax), dot(sq.xy, float2(-ax.y, ax.x)));
        head = max(head, -max(abs(rq.y) - 0.022, 0.030 - sq.z));
        add(s, head, M_SCREW);
        float3 kq = float3(abs(q.x) - KNOB_X, q.y - KNOB_S, q.z - 0.075);
        float kn = length(kq.xy) > 1.1 ? length(kq.xy) - 0.74 : sdKnob(kq) * 0.9;
        add(s, kn, M_KNOB);
    } else if (q.z >= 1.5 && q.y > -2.0 && q.y < 7.0) s.d = min(s.d, q.z - 1.4);

    // Below the panel: vinyl edge, then the laminated door.
    float3 e = float3(0.0, CREASE_Y, 0.0) + SLOPE_D * SLOPE_LEN;
    add(s, max(length(p.yz - e.yz - float2(-0.16, -0.18)) - 0.30, abs(p.x) - SIDE_X), M_VINYL);
    add(s, sdBox(p - float3(0.0, e.y - 15.4, e.z - 0.95), float3(SIDE_X, 15.0, 0.5), 0.02), M_WOOD);

    // Side panels and the hood, laminated, with black moulding along the front edge.
    float ax = abs(p.x) - SIDE_X - 0.40;
    float below = CREASE_Y - 0.2 - p.y, swell = sqrt(below * below + 2.6), knee = sqrt((below - 4.6) * (below - 4.6) + 1.2);
    float fz = 1.05 + 0.43 * (below + swell) - 0.43 * (below - 4.6 + knee);          // out over the panel, then straight down
    float lean = 0.43 * (below / swell - (below - 4.6) / knee), square = 1.0 / sqrt(1.0 + lean * lean);
    float side = max(max(abs(ax) - 0.38, p.y - HOOD_Y - 1.0), max((p.z - fz) * square, -p.z - 22.0));
    add(s, side, M_WOOD);
    add(s, max(length(float2(ax, (p.z - fz) * square)) - 0.44, p.y - HOOD_Y - 0.9), M_VINYL);
    float3 hp = p - float3(0.0, HOOD_Y + 0.55, -10.75);
    add(s, sdBox(hp, float3(SIDE_X + 1.05, 0.50, 11.6), 0.02), M_WOOD);
    add(s, max(length(float2(hp.y, hp.z - 11.6)) - 0.56, abs(p.x) - SIDE_X - 1.05), M_VINYL);

    // The room.
    add(s, p.z + 34.0, M_WALL);
    add(s, max(p.y + 42.0, p.z - 16.0), M_FLOOR);           // in front of the machine the room is painted light
    return s;
}

static float3 sceneNormal(float3 p, float e) {
    float2 k = float2(1, -1);
    return normalize(k.xyy * scene(p + k.xyy * e).d + k.yyx * scene(p + k.yyx * e).d + k.yxy * scene(p + k.yxy * e).d + k.xxx * scene(p + k.xxx * e).d);
}

static bool march(float3 o, float3 d, float tmax, thread float &t, thread int &m) {
    for (int i = 0; i < 220; i++) {
        Surf s = scene(o + d * t);
        if (s.d < 0.0004 + 0.000012 * t) { m = s.m; return true; }
        t += s.d * 0.92;
        if (t > tmax) return false;
    }
    m = scene(o + d * t).m;
    return true;
}
