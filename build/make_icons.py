# Draws the driver's icons (a house outline with a lit lamp) into build/assets/icons/.
# Run: python3 build/make_icons.py   (needs Pillow). The PNGs are committed, so the build doesn't need Python.
import os
from PIL import Image, ImageDraw, ImageFilter
out = os.path.join(os.path.dirname(__file__), "assets", "icons")
os.makedirs(out, exist_ok=True)
BLUE, LAMP = (88, 171, 245, 255), (255, 194, 74, 255)
def draw(n, tile=True):
    s = 4  # draw big, then shrink: smooth edges
    W = n * s
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    if tile:
        d.rounded_rectangle([W * .05, W * .05, W * .95, W * .95], radius=W * .2, fill=(43, 48, 53, 255), outline=BLUE, width=max(2, int(W * .035)))
    lw = max(2, int(W * .07))
    pts = [(W * .27, W * .76), (W * .27, W * .45), (W * .5, W * .26), (W * .73, W * .45), (W * .73, W * .76)]
    d.line(pts, fill=BLUE, width=lw, joint="curve")
    glow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([W * .34, W * .44, W * .66, W * .76], fill=(255, 194, 74, 150))
    im = Image.alpha_composite(im, glow.filter(ImageFilter.GaussianBlur(W * .05)))
    d = ImageDraw.Draw(im)
    d.ellipse([W * .43, W * .53, W * .57, W * .67], fill=LAMP)
    return im.resize((n, n), Image.LANCZOS)
for n in (70, 90, 300, 512, 1024):
    draw(n).save(os.path.join(out, f"experience_{n}.png"))
draw(64).save(os.path.join(os.path.dirname(__file__), "assets", "logo-web.png"))
print("icons written to", out)

# Draws each shape on a layer of its own, then lays it over the picture: drawing a see-through colour straight in
# would make the tile under it see-through too (the background would show through the switch's track)
class Comp:
    def __init__(self, im): self.im = im
    def __getattr__(self, name):
        def f(*a, **k):
            layer = Image.new("RGBA", self.im.size, (0, 0, 0, 0))
            getattr(ImageDraw.Draw(layer), name)(*a, **k)
            self.im.alpha_composite(layer)
        return f

# The companion Control button, in two styles the driver's Icon Style property picks (driver.xml display-icon states):
#   Glass switch (states enabled / disabled / partial / offline): a roof over a frosted switch; green glass when on
#   Ring (states ring_enabled / ...): a ring round a house with a dot in the middle; green when on
GREEN, GREEN_LT, RED, AMBER, GREY = (64, 200, 120, 255), (190, 245, 210, 255), (255, 143, 134, 255), (242, 163, 92, 255), (108, 118, 130, 255)
ROOF = (156, 199, 220, 255)
CTL_STATES = ("enabled", "disabled", "partial", "offline")
def glow_dot(im, cx, cy, r, col, W):
    g = Image.new("RGBA", im.size, (0, 0, 0, 0))
    ImageDraw.Draw(g).ellipse([cx - r * 1.7, cy - r * 1.7, cx + r * 1.7, cy + r * 1.7], fill=col[:3] + (150,))
    return Image.alpha_composite(im, g.filter(ImageFilter.GaussianBlur(W * .03)))
def glass_tile(d, W, dashed=False):
    d.rounded_rectangle([W * .05, W * .05, W * .95, W * .95], radius=W * .24, fill=(28, 33, 40, 235),
                        outline=(255, 255, 255, 40 if dashed else 70), width=max(2, int(W * .015)))
def control(n, state):
    s = 4
    W = n * s
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = Comp(im)
    off2 = state == "offline"
    glass_tile(d, W, off2)
    lw = max(2, int(W * .05))
    roof = GREY if off2 else ((92, 116, 130, 255) if state == "disabled" else ROOF)   # (dimmed, solid: see-through ends would overlap)
    d.line([(W * .24, W * .48), (W * .5, W * .25), (W * .76, W * .48)], fill=roof, width=lw, joint="curve")
    for x, y in ((W * .24, W * .48), (W * .76, W * .48), (W * .5, W * .25)):
        d.ellipse([x - lw / 2, y - lw / 2, x + lw / 2, y + lw / 2], fill=roof)
    x0, x1, y0, y1 = W * .24, W * .76, W * .55, W * .79
    h = y1 - y0
    ow = max(2, int(W * .022))
    track = {"enabled": (GREEN[:3] + (95,), GREEN), "disabled": ((255, 255, 255, 18), RED),
             "partial": ((255, 255, 255, 18), AMBER), "offline": ((0, 0, 0, 0), GREY)}[state]
    d.rounded_rectangle([x0, y0, x1, y1], radius=h / 2, fill=track[0], outline=track[1], width=ow)
    if state == "partial":   # the left half lit amber
        d.rounded_rectangle([x0 + ow, y0 + ow, (x0 + x1) / 2, y1 - ow], radius=(h - 2 * ow) / 2, fill=AMBER[:3] + (90,))
    r = h / 2 - W * .035
    cx = {"enabled": x1 - h / 2, "disabled": x0 + h / 2, "partial": (x0 + x1) / 2, "offline": x0 + h / 2}[state]
    cy = (y0 + y1) / 2
    if state == "enabled":
        im = glow_dot(im, cx, cy, r, GREEN, W)
        d = Comp(im)
    knob = {"enabled": GREEN_LT, "disabled": (217, 222, 228, 255), "partial": (255, 194, 143, 255), "offline": GREY}[state]
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=knob)
    return im.resize((n, n), Image.LANCZOS)
def ring(n, state):
    s = 4
    W = n * s
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = Comp(im)
    off2 = state == "offline"
    d.rounded_rectangle([W * .05, W * .05, W * .95, W * .95], radius=W * .24, fill=(11, 15, 22, 240),
                        outline=(255, 255, 255, 30 if off2 else 45), width=max(2, int(W * .015)))
    box = [W * .18, W * .18, W * .82, W * .82]
    rw = max(2, int(W * .06))
    if off2:
        for a in range(-90, 270, 20): d.arc(box, a, a + 8, fill=(74, 82, 92, 255), width=rw)
    else:
        d.arc(box, 0, 360, fill=(255, 255, 255, 26), width=rw)
        if state in ("enabled", "partial"):
            # the ring fills blue to amber (top left to bottom right), as the mock-up: all the way round when on
            mask = Image.new("L", im.size, 0)
            a0, a1 = (0, 360) if state == "enabled" else (-90, 135)
            ImageDraw.Draw(mask).arc(box, a0, a1, fill=255, width=rw)
            grad = Image.new("L", (64, 64))
            grad.putdata([max(0, min(255, int(255 * (x + y - 30) / 68))) for y in range(64) for x in range(64)])   # (across the ring)
            grad = grad.resize(im.size, Image.BILINEAR)
            col = Image.composite(Image.new("RGBA", im.size, AMBER), Image.new("RGBA", im.size, ROOF), grad)
            im.paste(col, (0, 0), mask)
            d = Comp(im)
        if state == "disabled":
            rr = W * .045
            d.ellipse([W * .5 - rr, W * .21 - rr, W * .5 + rr, W * .21 + rr], fill=RED)
    hw = max(2, int(W * .045))
    house = {"enabled": (244, 246, 248, 255), "partial": (244, 246, 248, 255), "disabled": (139, 151, 163, 255), "offline": (92, 101, 112, 255)}[state]
    pts = [(W * .37, W * .64), (W * .37, W * .47), (W * .5, W * .36), (W * .63, W * .47), (W * .63, W * .64)]
    d.line(pts, fill=house, width=hw, joint="curve")
    for x, y in (pts[0], pts[-1]): d.ellipse([x - hw / 2, y - hw / 2, x + hw / 2, y + hw / 2], fill=house)
    cx, cy, r = W * .5, W * .555, W * .055
    if state == "enabled":
        im = glow_dot(im, cx, cy, r, GREEN, W)
        d = Comp(im)
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=GREEN_LT)
        r2 = r * .62
        d.ellipse([cx - r2, cy - r2, cx + r2, cy + r2], fill=GREEN)
    elif state == "partial":
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=AMBER)
    elif state == "disabled":
        d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=house, width=max(1, int(W * .015)))
    return im.resize((n, n), Image.LANCZOS)
cdir = os.path.join(out, "control")
os.makedirs(cdir, exist_ok=True)
for st in CTL_STATES:
    for n in (70, 90, 300, 512, 1024):
        control(n, st).save(os.path.join(cdir, f"{st}_{n}.png"))
        ring(n, st).save(os.path.join(cdir, f"ring_{st}_{n}.png"))
print("control icons written to", cdir)

# The companion Floorplan button: a little floorplan (rooms, a door and a lit lamp); plan and offline
def floorplan(n, state):
    s = 4
    W = n * s
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([W * .05, W * .05, W * .95, W * .95], radius=W * .2, fill=(43, 48, 53, 255), outline=BLUE, width=max(2, int(W * .035)))
    col = BLUE if state == "plan" else (140, 150, 160, 255)
    lw = max(2, int(W * .045))
    d.rectangle([W * .22, W * .24, W * .78, W * .76], outline=col, width=lw)
    d.line([(W * .5, W * .24), (W * .5, W * .44)], fill=col, width=lw)
    d.line([(W * .5, W * .58), (W * .5, W * .76)], fill=col, width=lw)
    d.line([(W * .22, W * .5), (W * .38, W * .5)], fill=col, width=lw)
    if state == "plan":
        glow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        ImageDraw.Draw(glow).ellipse([W * .56, W * .32, W * .74, W * .5], fill=(255, 194, 74, 150))
        im = Image.alpha_composite(im, glow.filter(ImageFilter.GaussianBlur(W * .04)))
        d = ImageDraw.Draw(im)
        d.ellipse([W * .61, W * .37, W * .69, W * .45], fill=LAMP)
        d.rounded_rectangle([W * .58, W * .6, W * .72, W * .69], radius=W * .015, outline=(185, 155, 255, 255), width=max(1, int(W * .025)))
    return im.resize((n, n), Image.LANCZOS)
pdir = os.path.join(out, "plan")
os.makedirs(pdir, exist_ok=True)
for st in ("plan", "offline"):
    for n in (70, 90, 300, 512, 1024):
        floorplan(n, st).save(os.path.join(pdir, f"{st}_{n}.png"))
print("floorplan icons written to", pdir)

# Composer's icons (device_lg 32 px in the driver list, device_sm 16 px in the project tree): each driver on the
# Navigator icons' dark glass tile. The 16 px drawings are simpler, with thicker lines, so they stay readable.
# Coordinates are on a 100 x 100 grid, as the mock-up's.
C_BLUE, C_AMBER, C_GREEN, C_KNOB, C_TILE = (156, 199, 220, 255), (255, 194, 74, 255), (64, 200, 120, 255), (190, 245, 210, 255), (28, 33, 40, 255)
def composer(n, kind):
    big = n >= 32
    s = 8
    W = n * s
    u = W / 100
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = Comp(im)
    if big: d.rounded_rectangle([5 * u, 5 * u, 95 * u, 95 * u], radius=22 * u, fill=C_TILE, outline=(255, 255, 255, 71), width=max(1, int(2 * u)))
    else: d.rounded_rectangle([3 * u, 3 * u, 97 * u, 97 * u], radius=20 * u, fill=C_TILE, outline=(255, 255, 255, 77), width=max(1, int(4 * u)))
    def line(pts, col, w):
        pts = [(x * u, y * u) for x, y in pts]
        d.line(pts, fill=col, width=int(w * u), joint="curve")
        for x, y in (pts[0], pts[-1]): d.ellipse([x - w * u / 2, y - w * u / 2, x + w * u / 2, y + w * u / 2], fill=col)
    def dot(cx, cy, r, col): d.ellipse([(cx - r) * u, (cy - r) * u, (cx + r) * u, (cy + r) * u], fill=col)
    def glow(cx, cy, r, col):
        nonlocal im, d
        g = Image.new("RGBA", im.size, (0, 0, 0, 0))
        ImageDraw.Draw(g).ellipse([(cx - r) * u, (cy - r) * u, (cx + r) * u, (cy + r) * u], fill=col[:3] + (150,))
        im = Image.alpha_composite(im, g.filter(ImageFilter.GaussianBlur(4 * u)))
        d = Comp(im)
    if kind == "main":
        if big:
            line([(27, 76), (27, 45), (50, 26), (73, 45), (73, 76)], C_BLUE, 7); glow(50, 60, 15, C_AMBER); dot(50, 60, 7, C_AMBER)
        else:
            line([(24, 80), (24, 46), (50, 22), (76, 46), (76, 80)], C_BLUE, 13); dot(50, 61, 12, C_AMBER)
    elif kind == "control":
        if big:
            line([(24, 46), (50, 24), (76, 46)], C_BLUE, 6)
            d.rounded_rectangle([24 * u, 55 * u, 76 * u, 79 * u], radius=12 * u, fill=C_GREEN[:3] + (95,), outline=C_GREEN, width=int(2.5 * u))
            glow(64, 67, 11, C_GREEN); dot(64, 67, 8.5, C_KNOB)
        else:
            line([(18, 46), (50, 18), (82, 46)], C_BLUE, 12)
            d.rounded_rectangle([15 * u, 55 * u, 85 * u, 87 * u], radius=16 * u, fill=C_GREEN[:3] + (140,), outline=C_GREEN, width=int(6 * u))
            dot(69, 71, 10, C_KNOB)
    elif kind == "feedback":
        if big:
            bubble(d, u, C_BLUE, 6, (18, 20, 82, 66), (28, 0)); dot = None
            d.polygon([(x * u, y * u) for x, y in star(50, 43, 15)], fill=C_AMBER)
        else:
            bubble(d, u, C_BLUE, 11, (14, 16, 86, 68), (22, 0))
            d.polygon([(x * u, y * u) for x, y in star(50, 42, 17, .5)], fill=C_AMBER)
    else:   # the floorplan
        if big:
            w = 4.5
            d.rectangle([22 * u, 24 * u, 78 * u, 76 * u], outline=C_BLUE, width=int(w * u))
            line([(50, 24), (50, 44)], C_BLUE, w); line([(50, 58), (50, 76)], C_BLUE, w); line([(22, 50), (38, 50)], C_BLUE, w)
            glow(65, 41, 9, C_AMBER); dot(65, 41, 4.5, C_AMBER)
        else:
            w = 9
            d.rectangle([17 * u, 19 * u, 83 * u, 81 * u], outline=C_BLUE, width=int(w * u))
            line([(50, 19), (50, 46)], C_BLUE, w); line([(17, 52), (38, 52)], C_BLUE, w); dot(67, 38, 9, C_AMBER)
    return im.resize((n, n), Image.LANCZOS)
# The companion Feedback button (0.5.0): a speech bubble with a star in it, on the glass tile. feedback_new adds a
# dot (actions from the last day not scored yet); offline is grey.
import math
def star(cx, cy, r, k=.45):
    pts = []
    for i in range(10):
        a = -math.pi / 2 + i * math.pi / 5
        rr = r if i % 2 == 0 else r * k
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    return pts
def bubble(d, u, col, w, box, tail):
    x0, y0, x1, y1 = box
    d.rounded_rectangle([x0 * u, y0 * u, x1 * u, y1 * u], radius=13 * u, outline=col, width=int(w * u))
    # the tail, down from the bubble's lower left
    d.polygon([((tail[0]) * u, (y1 - w / 2) * u), ((tail[0] + 15) * u, (y1 - w / 2) * u), ((tail[0] - 2) * u, (y1 + 13) * u)], fill=col)
    d.polygon([((tail[0] + w * .9) * u, (y1 - w * 1.5) * u), ((tail[0] + 15 - w * .9) * u, (y1 - w * 1.5) * u), ((tail[0] + w * .2) * u, (y1 + 13 - w * 2.2) * u)], fill=C_TILE)
def feedback_icon(n, state):
    s = 4
    W = n * s
    u = W / 100
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = Comp(im)
    off2 = state == "offline"
    glass_tile(d, W, off2)
    col = GREY if off2 else ROOF
    bubble(d, u, col, 5.5, (20, 22, 80, 66), (30, 0))
    if not off2:
        glow = Image.new("RGBA", im.size, (0, 0, 0, 0))
        ImageDraw.Draw(glow).polygon([(x * u, y * u) for x, y in star(50, 44, 17)], fill=C_AMBER[:3] + (160,))
        im.alpha_composite(glow.filter(ImageFilter.GaussianBlur(3 * u)))
    d.polygon([(x * u, y * u) for x, y in star(50, 44, 14)], fill=GREY if off2 else C_AMBER)
    if state == "feedback_new":
        d.ellipse([70 * u, 9 * u, 91 * u, 30 * u], fill=(28, 33, 40, 255))
        d.ellipse([73 * u, 12 * u, 88 * u, 27 * u], fill=RED)
    return im.resize((n, n), Image.LANCZOS)
fdir = os.path.join(out, "feedback")
os.makedirs(fdir, exist_ok=True)
for st in ("feedback", "feedback_new", "offline"):
    for n in (70, 90, 300, 512, 1024):
        feedback_icon(n, st).save(os.path.join(fdir, f"{st}_{n}.png"))
print("feedback icons written to", fdir)

for kind, folder in (("main", out), ("control", cdir), ("plan", pdir), ("feedback", fdir)):
    composer(16, kind).save(os.path.join(folder, "device_sm.png"))
    composer(32, kind).save(os.path.join(folder, "device_lg.png"))
print("Composer icons written")
