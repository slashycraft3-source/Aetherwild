"""Procedural, licence-free textures for Aetherwild (no external assets).
Run: python3 tools/make_textures.py assets/textures
Outputs: bark_albedo/bark_normal (tileable), rock_albedo/rock_normal (tileable),
leaf_oak (RGBA branch card), needles_pine (RGBA branch card), grass_clump (RGBA)."""
import sys, os, math, random
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1] if len(sys.argv) > 1 else "assets/textures"
os.makedirs(OUT, exist_ok=True)

def fbm_tile(size, seed, beta=2.0, stretch=(1.0, 1.0)):
    """Tileable noise from a random-phase spectrum with 1/f^beta falloff. stretch>1 elongates features along that axis."""
    rng = np.random.default_rng(seed)
    fy = np.fft.fftfreq(size)[:, None] * stretch[0]
    fx = np.fft.fftfreq(size)[None, :] * stretch[1]
    f = np.sqrt(fx ** 2 + fy ** 2); f[0, 0] = 1.0
    spec = np.exp(2j * np.pi * rng.random((size, size))) / (f ** (beta / 2.0 + 0.5))
    spec[0, 0] = 0
    n = np.fft.ifft2(spec).real
    n = (n - n.min()) / (n.max() - n.min())
    return n

def to_normal(height, strength):
    gx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * strength
    gy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * strength
    nz = np.ones_like(height)
    l = np.sqrt(gx ** 2 + gy ** 2 + nz ** 2)
    n = np.stack([-gx / l, gy / l, nz / l], -1)  # +Y up in image space (OpenGL-style, what Godot expects)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8), "RGB")

def lerp_col(t, c0, c1):
    t = t[..., None]
    return np.array(c0) * (1 - t) + np.array(c1) * t

def save_rgb(arr, name):
    Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").save(os.path.join(OUT, name))

# ---------------------------------------------------------------- bark
S = 512
h1 = fbm_tile(S, 1, 2.4, (1.0, 0.16))          # long vertical fissures
h2 = fbm_tile(S, 2, 2.0, (1.0, 0.45))
ridge = 1.0 - np.abs(h1 * 2 - 1)                  # ridged: dark grooves where the noise crosses 0.5
bark_h = np.clip(0.65 * ridge ** 1.6 + 0.35 * h2, 0, 1)
col = lerp_col(bark_h, (46, 33, 24), (128, 98, 72))
col *= (0.82 + 0.3 * fbm_tile(S, 3, 1.8))[..., None]
save_rgb(col, "bark_albedo.png")
to_normal(bark_h, 9.0).save(os.path.join(OUT, "bark_normal.png"))

# ---------------------------------------------------------------- rock
r1 = fbm_tile(S, 11, 2.2)
r2 = fbm_tile(S, 12, 1.4)
crack = 1.0 - np.abs(fbm_tile(S, 13, 2.0) * 2 - 1)
rock_h = np.clip(0.55 * r1 + 0.25 * r2 + 0.35 * (crack ** 4), 0, 1)
rock_h = (rock_h - rock_h.min()) / (rock_h.max() - rock_h.min())
col = lerp_col(rock_h, (70, 67, 63), (150, 144, 135))
col *= (0.85 + 0.25 * fbm_tile(S, 14, 1.6))[..., None]
lichen = np.clip((fbm_tile(S, 15, 2.2) - 0.62) * 6, 0, 1)[..., None]   # sparse green-grey lichen patches
col = col * (1 - 0.35 * lichen) + np.array([95, 110, 70]) * 0.35 * lichen
col *= (1.0 - 0.45 * (crack ** 6))[..., None]
save_rgb(col, "rock_albedo.png")
to_normal(rock_h, 7.0).save(os.path.join(OUT, "rock_normal.png"))

# ---------------------------------------------------------------- foliage cards (RGBA, supersampled, colour-bled)
def finish_card(img, bleed_rgb, name, size):
    img = img.resize((size, size), Image.LANCZOS)
    a = np.asarray(img).astype(np.float32)
    alpha = a[..., 3:4] / 255.0
    rgb = a[..., :3] * alpha + np.array(bleed_rgb)[None, None, :] * (1 - alpha)   # avoid dark/white halos in mipmaps
    out = np.concatenate([rgb, a[..., 3:4]], -1)
    Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGBA").save(os.path.join(OUT, name))

def leaf_polygon(cx, cy, length, width, ang, tip_curl=0.0):
    pts = []
    n = 14
    for i in range(n + 1):                       # one side
        t = i / n
        w = math.sin(math.pi * t ** 0.85) * width * 0.5
        pts.append((t * length, w))
    for i in range(n, -1, -1):                   # other side
        t = i / n
        w = math.sin(math.pi * t ** 0.85) * width * 0.5
        pts.append((t * length, -w))
    ca, sa = math.cos(ang), math.sin(ang)
    out = []
    for x, y in pts:
        y += tip_curl * (x / length) ** 2 * length
        out.append((cx + x * ca - y * sa, cy + x * sa + y * ca))
    return out

def oak_card(size=512, ss=4, seed=5):
    rnd = random.Random(seed)
    W = size * ss
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    base = (W * 0.5, W * 0.97)
    def twig(p0, ang, length, depth):
        x0, y0 = p0
        x1, y1 = x0 + math.cos(ang) * length, y0 + math.sin(ang) * length
        d.line([(x0, y0), (x1, y1)], fill=(62, 44, 28, 255), width=max(2, int(W * 0.006 * (1.0 - depth * 0.25))))
        # leaves along the twig
        n = 5 if depth == 0 else 4
        for i in range(n):
            t = (i + 1) / (n + 1) + rnd.uniform(-0.04, 0.04)
            px, py = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
            for side in (-1, 1):
                a = ang + side * rnd.uniform(0.7, 1.15)
                g = rnd.uniform(0.75, 1.15)
                col = (int(46 * g), int(104 * g), int(30 * g), 255)
                L = W * rnd.uniform(0.20, 0.26)
                poly = leaf_polygon(px, py, L, L * 0.52, a, tip_curl=side * 0.08)
                d.polygon(poly, fill=col)
                ca, sa = math.cos(a), math.sin(a)
                d.line([(px, py), (px + ca * L * 0.9, py + sa * L * 0.9)], fill=(int(98 * g), int(150 * g), int(60 * g), 255), width=max(1, int(W * 0.002)))
        # terminal leaf
        g = rnd.uniform(0.85, 1.15)
        L = W * 0.25
        d.polygon(leaf_polygon(x1, y1, L, L * 0.55, ang), fill=(int(50 * g), int(112 * g), int(32 * g), 255))
        if depth < 1:
            for s in (-1, 1):
                twig((x0 + (x1 - x0) * 0.55, y0 + (y1 - y0) * 0.55), ang + s * rnd.uniform(0.5, 0.8), length * 0.55, depth + 1)
    twig(base, -math.pi / 2, W * 0.58, 0)
    for s in (-1, 1):
        twig((base[0], base[1] - W * 0.1), -math.pi / 2 + s * 0.6, W * 0.42, 1)
    finish_card(img, (48, 100, 32), "leaf_oak.png", size)

def pine_card(size=512, ss=4, seed=9):
    rnd = random.Random(seed)
    W = size * ss
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    x0, y0 = W * 0.5, W * 0.98
    top = W * 0.04
    d.line([(x0, y0), (x0, top)], fill=(70, 48, 30, 255), width=int(W * 0.008))
    n = 70
    for i in range(n):
        t = i / (n - 1)
        y = y0 - (y0 - top) * t
        reach = W * 0.48 * (math.sin(math.pi * (0.12 + 0.88 * t)) ** 0.7)   # leaf-shaped outline of needle length
        for side in (-1, 1):
            for _ in range(2):
                ang = side * rnd.uniform(0.9, 1.35)      # angle from the stem direction
                L = reach * rnd.uniform(0.85, 1.05)
                dx = math.sin(ang) * L
                dy = -math.cos(ang) * L * 0.35 - L * 0.12
                g = rnd.uniform(0.8, 1.2)
                col = (int(26 * g), int(70 * g), int(34 * g), 255)
                d.line([(x0, y), (x0 + dx, y + dy)], fill=col, width=max(3, int(W * 0.0062)))
    finish_card(img, (28, 70, 36), "needles_pine.png", size)

def grass_card(size=256, ss=4, seed=21):
    rnd = random.Random(seed)
    W = size * ss
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for _ in range(26):
        x0 = W * rnd.uniform(0.15, 0.85)
        h = W * rnd.uniform(0.45, 0.95)
        lean = rnd.uniform(-0.28, 0.28) * h
        w0 = W * rnd.uniform(0.018, 0.03)
        g = rnd.uniform(0.8, 1.2)
        pts_l, pts_r = [], []
        for i in range(11):
            t = i / 10
            cx = x0 + lean * t * t
            cy = W - h * t
            w = w0 * (1 - t) ** 0.8 + 1.5
            pts_l.append((cx - w, cy)); pts_r.append((cx + w, cy))
        poly = pts_l + pts_r[::-1]
        # base dark -> tip light is done by painting a few stacked polygons of increasing brightness
        d.polygon(poly, fill=(int(58 * g), int(108 * g), int(34 * g), 255))
        mid = [(p[0], p[1]) for p in pts_l[5:]] + [(p[0], p[1]) for p in pts_r[5:][::-1]]
        d.polygon(mid, fill=(int(96 * g), int(150 * g), int(52 * g), 255))
    finish_card(img, (60, 110, 36), "grass_clump.png", size)

oak_card(); pine_card(); grass_card()
print("wrote", sorted(os.listdir(OUT)))
