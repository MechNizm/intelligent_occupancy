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
