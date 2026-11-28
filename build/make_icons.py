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
draw(16, False).save(os.path.join(out, "device_sm.png"))
draw(32, False).save(os.path.join(out, "device_lg.png"))
for n in (70, 90, 300, 512, 1024):
    draw(n).save(os.path.join(out, f"experience_{n}.png"))
draw(64).save(os.path.join(os.path.dirname(__file__), "assets", "logo-web.png"))
print("icons written to", out)

# The companion Control button: a house with a switch in it, one picture per state (driver.xml display-icon states)
CTL = {"enabled": (65, 196, 120, 255), "disabled": (230, 90, 80, 255), "partial": (240, 170, 60, 255), "offline": (140, 150, 160, 255)}
def control(n, state):
    s = 4
    W = n * s
    col = CTL[state]
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([W * .05, W * .05, W * .95, W * .95], radius=W * .2, fill=(43, 48, 53, 255), outline=BLUE, width=max(2, int(W * .035)))
    lw = max(2, int(W * .06))
    d.line([(W * .2, W * .5), (W * .5, W * .22), (W * .8, W * .5)], fill=BLUE, width=lw, joint="curve")
    # the switch: a rounded track with its knob right (on), left (off) or in the middle (some rooms off)
    x0, x1, y0, y1 = W * .24, W * .76, W * .5, W * .76
    on = state == "enabled"
    d.rounded_rectangle([x0, y0, x1, y1], radius=(y1 - y0) / 2, fill=col if state != "offline" else (70, 76, 84, 255), outline=col, width=max(2, int(W * .03)))
    r = (y1 - y0) / 2 - W * .035
    cx = {"enabled": x1 - (y1 - y0) / 2, "disabled": x0 + (y1 - y0) / 2, "partial": (x0 + x1) / 2, "offline": x0 + (y1 - y0) / 2}[state]
    cy = (y0 + y1) / 2
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(245, 247, 250, 255) if state != "offline" else (150, 158, 166, 255))
    return im.resize((n, n), Image.LANCZOS)
cdir = os.path.join(out, "control")
os.makedirs(cdir, exist_ok=True)
for st in CTL:
    for n in (70, 90, 300, 512, 1024):
        control(n, st).save(os.path.join(cdir, f"{st}_{n}.png"))
control(16, "enabled").save(os.path.join(cdir, "device_sm.png"))
control(32, "enabled").save(os.path.join(cdir, "device_lg.png"))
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
floorplan(16, "plan").save(os.path.join(pdir, "device_sm.png"))
floorplan(32, "plan").save(os.path.join(pdir, "device_lg.png"))
print("floorplan icons written to", pdir)
