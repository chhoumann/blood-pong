# /// script
# dependencies = ["numpy"]
# ///
"""The launch cut. `uv run cut.py [size] [out]` films it from one real match between two machines."""
import os, re, subprocess, sys
import numpy as np

HERE, WORK, SEED = os.path.dirname(os.path.abspath(__file__)), os.environ.get('WORK', '/tmp/pong-launch'), 178
SIZE, OUT = int(sys.argv[1]) if len(sys.argv) > 1 else 1080, sys.argv[2] if len(sys.argv) > 2 else f'{WORK}/preview.mp4'
VIEW = (0, -1.55, 27.0)                        # centre x, y and height in inches. The camera never moves

# start in the match, seconds, room lights from and to, what the television shows (0 is the game)
shots = [
    (11.60, 5.1, 1.00, 1.00, 0),               # plain Pong, until somebody misses
    (37.65, 1.9, 0.97, 0.97, 0),               # then one miss after another as the night goes on
    (107.05, 1.8, 0.93, 0.93, 0),
    (163.00, 1.7, 0.89, 0.89, 0),
    (205.70, 1.6, 0.85, 0.85, 0),
    (244.90, 1.5, 0.81, 0.81, 0),
    (282.65, 1.5, 0.77, 0.77, 0),
    (317.35, 2.0, 0.73, 0.73, 0),              # 8-10: one more and it is over
    (352.95, 2.4, 0.70, 0.70, 0),              # 10-10
    (377.50, 9.8, 0.68, 0.60, 0),              # the last rally, all of it
    (387.30, 4.3, 0.60, 0.43, 0),              # it bleeds out, and the lights go down
]
end = shots[-1][0] + shots[-1][1]
for wait, length, a, b, card in [(0, 0.8, 0.43, 0.41, 1), (0.8, 0.95, 0.41, 0.39, 2), (1.75, 3.9, 0.39, 0.36, 3)]: shots.append((end + wait, length, a, b, card))

os.makedirs(WORK, exist_ok=True)
with open(f'{WORK}/shots.txt', 'w') as f:
    for s, n, a, b, card in shots: f.write(' '.join(f'{x:.5f}' for x in (s, n, *VIEW, a, b, card)) + '\n')
env = dict(os.environ, SEED=str(SEED), WORK=WORK)
subprocess.run([f'{HERE}/film.sh'], env=dict(env, MODE='1', LOG=f'{WORK}/notes.txt'), check=True)
subprocess.run([f'{HERE}/film.sh'], env=dict(env, BUILD='0', MODE='2', SIZE=str(SIZE), SHOTS=f'{WORK}/shots.txt', OUT=f'{WORK}/picture.mp4'), check=True)

# ---- sound -------------------------------------------------------------------------------------
RATE = 48000; total = sum(s[1] for s in shots); out = np.zeros(int((total + 1) * RATE)); rng = np.random.default_rng(1972)
cue = [np.fromfile(f'{WORK}/cue{i}.f32', np.float32).astype(float) for i in range(3)]
def lay(s, at, gain=1.0):
    i = int(at * RATE)
    if 0 <= i < len(out): n = min(len(s), len(out) - i); out[i:i + n] += s[:n] * gain
def thump(hz, seconds, gain):                   # a chest: a low knock, with enough above it for a phone's speaker
    t = np.arange(int(seconds * RATE)) / RATE; f = hz * (1 + 0.5 * np.exp(-t / 0.02))
    body = np.sin(2 * np.pi * np.cumsum(f) / RATE) + 0.55 * np.sin(2 * np.pi * np.cumsum(2.6 * f) / RATE) * np.exp(-t / 0.045)
    return gain * body * np.exp(-t / 0.075) * np.minimum(t / 0.004, 1)
heart = np.zeros(int(0.7 * RATE)); a, b = thump(56, 0.4, 0.40), thump(50, 0.4, 0.27); heart[:len(a)] += a; k = int(0.23 * RATE); heart[k:k + len(b)] += b

notes = [(float(m[1]), m[2]) for m in (re.match(r'([\d.]+) (\S+)', l) for l in open(f'{WORK}/notes.txt')) if m]
lost, at = next(t for t, n in notes if n == 'END'), 0.0
for start, n, _, _, card in shots:
    if card == 0:
        for t, name in notes:
            if name.startswith('Cue.') and start <= t < start + n: lay(cue[['Cue.Paddle', 'Cue.Wall', 'Cue.Point'].index(name)], at + t - start)
        if start > 317:                          # match point: the machine's own pulse, until it is lost
            for beat in np.arange(np.ceil(start * 1.25) / 1.25, min(start + n, lost), 0.8): lay(heart, at + beat - start)
    elif card > 1: lay(cue[{2: 0, 3: 2}[card]], at)
    at += n
t = np.arange(len(out)) / RATE                  # a set humming in a quiet room
hum = 0.0030 * np.sin(2 * np.pi * 120 * t) + 0.0016 * np.sin(2 * np.pi * 240 * t + 1) + 0.0007 * np.sin(2 * np.pi * 360 * t + 2)
air = np.convolve(rng.standard_normal(len(out)), np.ones(48) / 48, 'same') * 0.010
out = np.tanh((out + hum + air) * 1.75)[:int(total * RATE)]
fade = int(0.6 * RATE); out[-fade:] *= np.linspace(1, 0, fade) ** 1.5; out[:2400] *= np.linspace(0, 1, 2400)
stereo = np.repeat((out * 0.94 * 32767).astype('<i2')[:, None], 2, 1)
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', f'{WORK}/picture.mp4', '-f', 's16le', '-ar', str(RATE), '-ac', '2', '-i', '-',
    '-vf', f'noise=alls=3:allf=t,fade=t=out:st={total - 0.6}:d=0.6,format=yuv420p', '-c:v', 'libx264', '-preset', 'slow', '-crf', '15', '-profile:v', 'high', '-r', '60', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709',
    '-c:a', 'aac', '-b:a', '192k', '-shortest', '-movflags', '+faststart', OUT], input=stereo.tobytes(), check=True)
print(f'{OUT}: {total:.1f}s')
